import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// What a change of network does when the link, the session or the robot changes under it.
/// A suite of its own because `BLEWiFiModelTests` is near SwiftLint's type length limit.
@MainActor
@Suite("BLE recovery console — Wi-Fi, the edges", .timeLimit(.minutes(1)))
struct BLEWiFiChangeEdgeTests {
    private func unlockedConsole(
        _ transport: StubBLETransport,
        joinTimeout: Duration = .milliseconds(300)
    ) async -> BLEConsoleModel {
        var configuration = BLELink.Configuration()
        configuration.joinTimeout = joinTimeout
        configuration.joinPollInterval = .milliseconds(10)
        configuration.statusRefresh = .milliseconds(50)
        let model = BLEConsoleModel { BLELink(transport: transport, configuration: configuration) }
        model.startScan()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        await model.wifi.loadStatusIfNeeded()
        return model
    }

    // MARK: - The saved networks

    /// A drop after the robot took the password leaves no reading of this join, and the
    /// status from before it still lists Office. A failed join removes Office from the
    /// robot, so the screen must not offer it as saved.
    @Test("a join with no reading does not bring back a network that the robot can have removed")
    func keepsARemovedNetworkRemoved() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.losesLinkOnJoin = .afterTheReply
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office"
        #expect(wifi.chosenNetworkIsSaved)

        await wifi.join()

        #expect(wifi.savedNetworks == ["Home"])
    }

    // MARK: - A link that fails during the join

    /// The robot has the password, and its reply is lost. It can be joining Office now.
    @Test("a reply lost after the password went out does not say the robot never tried")
    func doesNotClaimARefusalWhenTheReplyIsLost() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.losesLinkOnJoin = .beforeTheReply
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office"

        await wifi.join()

        #expect(wifi.phase == .unconfirmed(ssid: "Office"))
        #expect(wifi.canGoBack == false)
    }

    /// The reply arrives and every poll after it fails. Nothing says the robot gave up.
    @Test("polls that all fail do not say the robot removed the network")
    func doesNotClaimAFailureWithoutAReading() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.losesLinkOnJoin = .afterTheReply
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office"

        await wifi.join()

        #expect(wifi.phase == .unconfirmed(ssid: "Office"))
        #expect(wifi.canGoBack == false)
        #expect(wifi.statusIsCurrent == false)
    }

    /// The console stops the link on its way out, and that ends the join. The screen it
    /// leaves behind must read as reset, not as a join that went wrong.
    @Test("a join that the closed console cut off does not write over the reset screen")
    func leavesTheResetScreenAlone() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.losesLinkOnJoin = .afterTheReply
        let budget = Duration.seconds(20)
        let model = await unlockedConsole(transport, joinTimeout: budget)
        let wifi = model.wifi
        wifi.selected = "Office"

        let start = ContinuousClock.now
        let join = Task { await wifi.join() }
        await waitUntil("the password is sent") {
            transport.writtenCommands.contains { $0.hasPrefix("WIFI_CONNECT_ENC") }
        }
        model.stop()
        await join.value

        #expect(wifi.phase == .editing)
        #expect(ContinuousClock.now - start < budget / 2)
    }

    /// The console can close while the write of the password is still on its way back. The
    /// wait does not exist yet then, so there is nothing to cancel, and it started later
    /// and polled the next link for the whole budget. The time is the assertion (rule 7).
    @Test("a join that loses its console before it starts to wait does not wait")
    func doesNotWaitOnALinkThatEnded() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.losesLinkOnJoin = .afterTheReply
        let budget = Duration.seconds(20)
        let model = await unlockedConsole(transport, joinTimeout: budget)
        model.wifi.selected = "Office"
        transport.afterTheSealedPassword = { await model.stop() }

        let start = ContinuousClock.now
        await model.wifi.join()

        #expect(model.wifi.phase == .editing)
        #expect(ContinuousClock.now - start < budget / 2)
    }

    @Test("a join whose link ends before it sends the password does not send it")
    func keepsThePasswordFromTheNextLink() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        let model = await unlockedConsole(transport)
        model.wifi.selected = "Office"
        transport.beforeAStatusRead = { await model.stop() }

        await model.wifi.join()

        #expect(transport.writtenCommands.contains { $0.hasPrefix("WIFI_CONNECT_ENC") } == false)
    }

    // MARK: - The status

    /// The daemon behind the Bluetooth service can miss one request. The saved networks
    /// must come back with the next read, not wait for a new link or a script.
    @Test("a status read that failed is read again")
    func readsAgainAfterAFailedRead() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.savedNetworks = nil
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        #expect(wifi.readFailure != nil)

        transport.savedNetworks = ["Home", "Office"]
        await wifi.loadStatusIfNeeded()

        #expect(wifi.savedNetworks == ["Home", "Office"])
        #expect(wifi.readFailure == nil)
    }

    // MARK: - The network name

    /// "Office " and "Office" are two networks, and the robot saved the first.
    @Test("a saved network goes out as the robot spelled it")
    func sendsASavedNameAsSpelled() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.savedNetworks = ["Home", "Office "]
        transport.networkStatusAfterJoin = "CONNECTED [wlan0] 192.168.7.20"
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office "

        #expect(wifi.ssid == "Office ")
        #expect(wifi.chosenNetworkIsSaved)
        await wifi.join()

        let sealed = transport.writtenCommands.first { $0.hasPrefix("WIFI_CONNECT_ENC ") }
        #expect(sealed?.contains(#""ssid":"Office ""#) == true)
    }

    // MARK: - The PIN session

    /// The prompt says to enter the code and send again. What goes out then must be the
    /// network the reader sent last, the previous one, and not the one that failed.
    @Test("a session that ends during the way back keeps the way back in the editor")
    func keepsTheWayBackWhenTheSessionEnds() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.unjoinable = ["Office": "Secrets were required, but not provided."]
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office"
        wifi.password = "office-password"
        await wifi.join()
        #expect(wifi.canGoBack)

        transport.sessionEnded = true
        await wifi.goBack()

        #expect(model.stage == .locked)
        #expect(wifi.phase == .editing)
        #expect(wifi.ssid == "Home")
        #expect(wifi.password.isEmpty)
        #expect(wifi.chosenNetworkIsSaved)
    }

    // MARK: - Another robot

    @Test("a robot linked after Try again does not get the form of the first robot")
    func startsTheFormAgainForAnotherRobot() async {
        let transport = BLEWiFiModelTests.robotOnHome()
        transport.unjoinable = ["Office": "Secrets were required, but not provided."]
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office"
        wifi.password = "office-password"
        await wifi.join()
        #expect(wifi.previousNetwork == "Home")

        await waitUntil("the link listens") { transport.isObservingEvents }
        transport.emit(.disconnected(reason: nil, failure: .stalePairing))
        await waitUntil("the stale pairing is shown") { model.pairingIsStale }
        model.scanAgain()
        transport.hardwareID = "ffeeddccbbaa0099"
        await model.connect(to: UUID())

        #expect(wifi.phase == .editing)
        #expect(wifi.password.isEmpty)
        #expect(wifi.selected == nil)
        #expect(wifi.previousNetwork == nil)
        #expect(wifi.canGoBack == false)
    }
}
