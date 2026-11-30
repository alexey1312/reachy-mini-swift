import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// The recovery console moves a robot that is already set up to another network. What
/// matters is what the robot is told, what the screen believes afterwards, and that a
/// session the robot ended asks for the code rather than failing.
@MainActor
@Suite("BLE recovery console — Wi-Fi", .timeLimit(.minutes(1)))
struct BLEWiFiModelTests {
    private static func configuration() -> BLELink.Configuration {
        var configuration = BLELink.Configuration()
        configuration.joinTimeout = .seconds(10)
        configuration.joinPollInterval = .milliseconds(10)
        configuration.statusRefresh = .milliseconds(50)
        return configuration
    }

    /// A robot on Home, with Home and Office saved.
    private static func robotOnHome() -> StubBLETransport {
        let transport = StubBLETransport(networkStatus: "CONNECTED [wlan0] 192.168.1.42")
        transport.reportedMode = "wlan"
        transport.reportedNetwork = "Home"
        transport.savedNetworks = ["Home", "Office"]
        return transport
    }

    private func unlockedConsole(_ transport: StubBLETransport) async -> BLEConsoleModel {
        let configuration = Self.configuration()
        let model = BLEConsoleModel { BLELink(transport: transport, configuration: configuration) }
        model.startScan()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        await model.wifi.loadStatusIfNeeded()
        return model
    }

    private func statusReads(_ transport: StubBLETransport) -> Int {
        transport.writtenCommands.filter { $0 == "WIFI_STATUS" }.count
    }

    private func sealedJoins(_ transport: StubBLETransport) -> [String] {
        transport.writtenCommands.filter { $0.hasPrefix("WIFI_CONNECT_ENC ") }
    }

    // MARK: - Status

    @Test("the status names the network, its address and the saved networks, and nothing is scanned")
    func readsTheStatus() async {
        let transport = Self.robotOnHome()
        let model = await unlockedConsole(transport)
        let wifi = model.wifi

        #expect(model.stage == .unlocked)
        #expect(wifi.currentNetwork == "Home")
        #expect(wifi.address == "192.168.1.42")
        #expect(wifi.savedNetworks == ["Home", "Office"])
        #expect(wifi.readFailure == nil)
        // The network the robot is on is not offered: joining it again changes nothing.
        #expect(wifi.choices == ["Office"])
        #expect(wifi.selected == "Office")
        #expect(transport.writtenCommands.contains("WIFI_SCAN") == false)

        // Coming back to the sheet does not read again: the characteristic can lag.
        let reads = statusReads(transport)
        await wifi.loadStatusIfNeeded()
        #expect(statusReads(transport) == reads)
    }

    @Test("a robot whose daemon says nothing still offers a typed network")
    func toleratesAnUnansweredStatus() async {
        let transport = Self.robotOnHome()
        transport.savedNetworks = nil
        let model = await unlockedConsole(transport)
        let wifi = model.wifi

        #expect(wifi.savedNetworks == nil)
        #expect(wifi.readFailure != nil)
        #expect(wifi.choices.isEmpty)
        #expect(wifi.selected == nil)
    }

    @Test("a scan goes out only when asked, and adds what it found after the saved networks")
    func scansOnlyWhenAsked() async {
        let transport = Self.robotOnHome()
        transport.scanReply = #"["Cafe","Office","reachy-mini-ap"]"#
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        #expect(wifi.hasScanned == false)

        await wifi.scan()

        #expect(transport.writtenCommands.filter { $0 == "WIFI_SCAN" }.count == 1)
        #expect(wifi.hasScanned)
        #expect(wifi.choices == ["Office", "Cafe"])
    }

    // MARK: - Joining

    /// The robot joins a saved network with the password it keeps (`nmcli connection up`).
    @Test("a saved network joins with an empty password, and the robot names it")
    func joinsASavedNetwork() async {
        let transport = Self.robotOnHome()
        transport.networkStatusAfterJoin = "CONNECTED [wlan0] 192.168.7.20"
        let model = await unlockedConsole(transport)
        let wifi = model.wifi

        wifi.selected = "Office"
        #expect(wifi.password.isEmpty)
        #expect(wifi.chosenNetworkIsSaved)
        #expect(wifi.canJoin)

        await wifi.join()

        #expect(wifi.phase == .joined(ssid: "Office", address: "192.168.7.20"))
        #expect(wifi.previousNetwork == "Home")
        #expect(wifi.currentNetwork == "Office")
        #expect(sealedJoins(transport).first?.contains(#""ssid":"Office""#) == true)
    }

    @Test("a typed network needs a password, and goes out as typed")
    func joinsATypedNetwork() async {
        let transport = Self.robotOnHome()
        transport.networkStatusAfterJoin = "CONNECTED [wlan0] 10.0.0.7"
        let model = await unlockedConsole(transport)
        let wifi = model.wifi

        wifi.selected = nil
        wifi.manualSSID = " Guest Wi-Fi "
        #expect(wifi.canJoin == false)
        wifi.password = "hunter2"
        #expect(wifi.canJoin)

        await wifi.join()

        #expect(wifi.phase == .joined(ssid: "Guest Wi-Fi", address: "10.0.0.7"))
        // Held no longer than the join that needed it.
        #expect(wifi.password.isEmpty)
        #expect(wifi.savedNetworks?.contains("Guest Wi-Fi") == true)
        let sealed = sealedJoins(transport).first
        #expect(sealed?.contains(#""ssid":"Guest Wi-Fi""#) == true)
        #expect(sealed?.contains("hunter2") == false)
    }

    /// A failed join puts the robot on its hotspot, not back on Home, and Home stays saved.
    /// The robot's own failure ends the wait; waiting out the budget would end on the same
    /// outcome, so the time it took is part of what is checked (rule 7).
    @Test("a failed join shows what the robot reported, and sends it back to the network it left")
    func goesBackAfterAFailedJoin() async {
        let transport = Self.robotOnHome()
        transport.unjoinable = ["Office": "Secrets were required, but not provided."]
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office"

        let start = ContinuousClock.now
        await wifi.join()
        let elapsed = ContinuousClock.now - start

        #expect(wifi.phase == .failed(ssid: "Office", reason: "Secrets were required, but not provided."))
        #expect(elapsed < .seconds(5))
        #expect(wifi.currentNetwork == nil)
        // The robot removes a network it could not join.
        #expect(wifi.savedNetworks == ["Home"])
        #expect(wifi.canGoBack)
        #expect(wifi.previousNetwork == "Home")

        transport.networkStatusAfterJoin = "CONNECTED [wlan0] 192.168.1.42"
        await wifi.goBack()

        #expect(wifi.phase == .joined(ssid: "Home", address: "192.168.1.42"))
        #expect(sealedJoins(transport).count == 2)
        #expect(sealedJoins(transport).last?.contains(#""ssid":"Home""#) == true)
    }

    @Test("a failed return to the network it left offers no second return")
    func offersNoReturnToARemovedNetwork() async {
        let transport = Self.robotOnHome()
        transport.unjoinable = ["Office": "No network with SSID 'Office' found.", "Home": "Timeout."]
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = "Office"
        await wifi.join()

        await wifi.goBack()

        #expect(wifi.phase == .failed(ssid: "Home", reason: "Timeout."))
        #expect(wifi.canGoBack == false)
        wifi.editAgain()
        #expect(wifi.phase == .editing)
    }

    // MARK: - The PIN session

    @Test("a scan the robot refuses for want of a session asks for the code, and keeps the choice")
    func asksForTheCodeOnARefusedScan() async {
        let transport = Self.robotOnHome()
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = nil
        wifi.manualSSID = "Guest Wi-Fi"
        transport.sessionEnded = true

        await wifi.scan()

        #expect(model.stage == .locked)
        // Not the robot's raw `ERROR: Not connected`.
        #expect(wifi.scanFailure == nil)
        #expect(wifi.manualSSID == "Guest Wi-Fi")

        model.pinInput = transport.pin
        await model.submitPIN()
        #expect(model.stage == .unlocked)
        await wifi.scan()
        #expect(wifi.hasScanned)
    }

    @Test("a join the robot refuses for want of a session asks for the code, not for a new password")
    func asksForTheCodeOnARefusedJoin() async {
        let transport = Self.robotOnHome()
        let model = await unlockedConsole(transport)
        let wifi = model.wifi
        wifi.selected = nil
        wifi.manualSSID = "Guest Wi-Fi"
        wifi.password = "hunter2"
        transport.sessionEnded = true

        await wifi.join()

        #expect(model.stage == .locked)
        #expect(wifi.phase == .editing)
        #expect(wifi.password == "hunter2")

        transport.networkStatusAfterJoin = "CONNECTED [wlan0] 10.0.0.7"
        model.pinInput = transport.pin
        await model.submitPIN()
        await wifi.join()

        #expect(wifi.phase == .joined(ssid: "Guest Wi-Fi", address: "10.0.0.7"))
    }

    /// A script can change the network, and the console asks for the code after every
    /// script. The robot's Wi-Fi session would outlive the script; the console's does not.
    @Test("after a script the status waits for the code, and is read again once it is back")
    func rereadsAfterAScript() async {
        let transport = Self.robotOnHome()
        let model = await unlockedConsole(transport)
        let reads = statusReads(transport)

        await model.run(BLERecoveryScript.describing("HOTSPOT"))
        #expect(model.stage == .locked)
        await model.wifi.loadStatusIfNeeded()
        #expect(statusReads(transport) == reads)

        model.pinInput = transport.pin
        await model.submitPIN()
        await model.wifi.loadStatusIfNeeded()
        #expect(statusReads(transport) == reads + 1)
    }

    @Test("a new link reads the status again")
    func rereadsOnANewLink() async {
        let transport = Self.robotOnHome()
        let model = await unlockedConsole(transport)
        let reads = statusReads(transport)

        model.scanAgain()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        await model.wifi.loadStatusIfNeeded()

        #expect(statusReads(transport) == reads + 1)
    }
}
