import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// What the flow does with what the link reports beside its steps: a radio that is off, a
/// stale pairing, the robot's saved networks, and the address a join ends on.
///
/// A suite of its own because `OnboardingModelTests` is near SwiftLint's type length limit.
@MainActor
@Suite("Onboarding and the Bluetooth link", .timeLimit(.minutes(1)))
struct OnboardingLinkTests {
    private static func configuration(timeout: Duration) -> BLELink.Configuration {
        var configuration = BLELink.Configuration()
        configuration.joinTimeout = timeout
        configuration.joinPollInterval = .milliseconds(10)
        return configuration
    }

    private func makeModel(
        _ transport: StubBLETransport,
        timeout: Duration = .seconds(10)
    ) -> OnboardingModel {
        let configuration = Self.configuration(timeout: timeout)
        return OnboardingModel { BLELink(transport: transport, configuration: configuration) }
    }

    private func unlockedModel(
        _ transport: StubBLETransport,
        timeout: Duration = .seconds(10)
    ) async -> OnboardingModel {
        let model = makeModel(transport, timeout: timeout)
        model.beginScan()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        await model.skipName()
        return model
    }

    // MARK: - Bluetooth off

    /// The panel says to turn Bluetooth on and that the list will fill in, so the scan has
    /// to be waiting when it does.
    @Test("a scan started with the radio off waits, and fills in once it is on")
    func waitsForTheRadio() async {
        let transport = StubBLETransport()
        transport.availability = .poweredOff
        let model = makeModel(transport)

        model.beginScan()

        #expect(model.errorMessage == nil)
        #expect(transport.scanRequestCount == 1)

        await waitUntil("the link listens") { transport.isObservingEvents }
        transport.emit(.availabilityChanged(.poweredOff))
        await waitUntil("the radio reads off") { model.availability == .poweredOff }

        transport.availability = .ready
        transport.emit(.availabilityChanged(.ready))
        transport.advertise([BLEPeripheralSnapshot(id: UUID(), name: "ReachyMini", rssi: -50)])

        await waitUntil("the robot is listed") { model.discovered.count == 1 }
        #expect(model.availability == .ready)
        #expect(model.errorMessage == nil)
    }

    @Test("a refusal the person cannot undo from Control Centre still fails at once")
    func stillRefusesWithoutPermission() {
        let transport = StubBLETransport()
        transport.availability = .unauthorized
        let model = makeModel(transport)

        model.beginScan()

        #expect(model.errorMessage != nil)
        #expect(transport.scanRequestCount == 0)
    }

    // MARK: - Stale pairing

    @Test("a stale pairing on connect shows how to remove it, and Try again scans afresh")
    func showsAStalePairingFromConnect() async {
        let transport = StubBLETransport()
        transport.connectError = BLETransportError.stalePairing
        let model = makeModel(transport)
        model.beginScan()

        await model.connect(to: UUID())

        #expect(model.step == .scan)
        #expect(model.showsStalePairing)

        transport.connectError = nil
        model.scanAgain()

        #expect(model.showsStalePairing == false)
        #expect(model.step == .scan)
        #expect(transport.scanRequestCount == 2)
    }

    /// iOS usually reports it as the reason for a drop just after the link came up, which
    /// is a step later than the connect.
    @Test("a drop that names a stale pairing takes over the step the flow is on")
    func showsAStalePairingFromADrop() async {
        let transport = StubBLETransport()
        let model = makeModel(transport)
        model.beginScan()
        await model.connect(to: UUID())
        #expect(model.step == .pin)
        #expect(model.showsStalePairing == false)

        await waitUntil("the link listens") { transport.isObservingEvents }
        transport.emit(.disconnected(reason: nil, failure: .stalePairing))

        await waitUntil("the stale pairing is shown") { model.showsStalePairing }

        model.scanAgain()

        #expect(model.step == .scan)
        #expect(model.showsStalePairing == false)
        #expect(transport.disconnectCount >= 1)
    }

    // MARK: - Saved networks

    /// The robot joins a network it has saved with the password it keeps (`nmcli connection
    /// up`), so asking for one would only stop a rejoin that works.
    @Test("a network the robot has saved may go without a password")
    func joinsASavedNetworkWithoutAPassword() async {
        let transport = StubBLETransport()
        transport.savedNetworks = ["Home"]
        let model = await unlockedModel(transport)

        #expect(model.selectedSSID == "Home")
        #expect(model.password.isEmpty)
        #expect(model.robotHasSavedNetwork)
        #expect(model.canJoin)

        model.selectedSSID = nil
        model.manualSSID = "Guest Wi-Fi"

        #expect(model.robotHasSavedNetwork == false)
        #expect(model.canJoin == false)
    }

    @Test("a robot that does not list its saved networks still needs a password")
    func asksForAPasswordWhenTheListIsUnknown() async {
        let transport = StubBLETransport()
        let model = await unlockedModel(transport)

        #expect(model.selectedSSID == "Home")
        #expect(model.canJoin == false)
    }

    // MARK: - The address after a join

    /// The robot reads `CONNECTED` as soon as any interface has an address. The handoff needs
    /// `wlan0`'s, and a read after the wait could return another interface's.
    @Test("the handoff gets wlan0's address, not the first interface that had one")
    func handsOverTheLANAddress() async {
        let transport = StubBLETransport()
        transport.networkStatusesAfterJoin = [
            "CONNECTED [usb0] 192.168.7.2",
            "CONNECTED [usb0] 192.168.7.2",
            "CONNECTED [usb0] 192.168.7.2 ; [wlan0] 192.168.1.42",
        ]
        let model = await unlockedModel(transport)

        model.password = "hunter2"
        await model.join()

        #expect(model.joinState == .joined)
        #expect(model.finish().address == RobotAddress(parsing: "192.168.1.42"))
    }

    /// The robot reads `CONNECTED` while only `usb0` has an address, and `wlan0` may never
    /// get one. That is not a join, and the flow must not offer to finish.
    @Test("a robot whose only address is not wlan0's has not joined")
    func doesNotJoinOnAnotherInterface() async {
        let transport = StubBLETransport()
        transport.networkStatusesAfterJoin = ["CONNECTED [usb0] 192.168.7.2"]
        let model = await unlockedModel(transport, timeout: .milliseconds(200))

        model.password = "hunter2"
        await model.join()

        #expect(model.joinState == .gaveUp)
        #expect(model.password == "hunter2")
    }

    // MARK: - After a join

    /// The robot removes a network it could not join (`remove_connection`), so the password
    /// it kept for that network is gone too.
    @Test("a failed join asks for the password of the network the robot removed")
    func forgetsASavedNetworkAfterAFailedJoin() async {
        let transport = StubBLETransport()
        transport.savedNetworks = ["Home"]
        // The stub joins any network it is not told to fail on, and says so by name.
        transport.unjoinable = ["Home": "Secrets were required, but not provided."]
        let model = await unlockedModel(transport, timeout: .milliseconds(100))
        #expect(model.canJoin)

        await model.join()
        #expect(model.joinState == .gaveUp)
        model.editNetwork()

        #expect(model.selectedSSID == "Home")
        #expect(model.robotHasSavedNetwork == false)
        #expect(model.canJoin == false)
    }

    /// The robot lists its saved networks only inside the PIN session, which a drop ends.
    @Test("a drop forgets which networks the robot has saved")
    func forgetsTheSavedNetworksOnADrop() async {
        let transport = StubBLETransport()
        transport.savedNetworks = ["Home"]
        let model = await unlockedModel(transport)
        #expect(model.robotHasSavedNetwork)

        await waitUntil("the link listens") { transport.isObservingEvents }
        transport.emit(.disconnected(reason: nil))

        await waitUntil("the saved networks are forgotten") { model.robotHasSavedNetwork == false }
        #expect(model.canJoin == false)
    }

    /// The robot is on the network and the handoff needs no Bluetooth, so a late drop
    /// must not put pairing steps in front of "Continue".
    @Test("a stale pairing after a join leaves the way to the handoff open")
    func keepsTheHandoffAfterAJoin() async {
        let transport = StubBLETransport()
        transport.networkStatusAfterJoin = "CONNECTED [wlan0] 192.168.1.42"
        let model = await unlockedModel(transport)
        model.password = "hunter2"
        await model.join()
        #expect(model.joinState == .joined)

        await waitUntil("the link listens") { transport.isObservingEvents }
        transport.emit(.disconnected(reason: nil, failure: .stalePairing))
        await waitUntil("the link has the stale pairing") { model.session?.pairingIsStale == true }

        #expect(model.showsStalePairing == false)
        await model.continueAfterJoin()
        #expect(model.finish().address == RobotAddress(parsing: "192.168.1.42"))
    }

    // MARK: - A stale pairing that a command reports

    /// CoreBluetooth can report the old keys on a write, with no drop after it.
    @Test("a stale pairing that the rename reports shows how to remove it")
    func showsAStalePairingFromTheRename() async {
        let transport = StubBLETransport()
        let model = makeModel(transport)
        model.beginScan()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        #expect(model.step == .name)

        transport.writeError = BLETransportError.stalePairing
        model.nameInput = "Rex"
        await model.submitName()

        #expect(model.showsStalePairing)
    }

    @Test("a stale pairing that the join reports shows how to remove it")
    func showsAStalePairingFromTheJoin() async {
        let transport = StubBLETransport()
        let model = await unlockedModel(transport)
        model.password = "hunter2"

        transport.writeError = BLETransportError.stalePairing
        await model.join()

        #expect(model.step == .joining)
        #expect(model.showsStalePairing)
    }

    /// A join that runs on after "Try again" reads from the next link, maybe from another
    /// robot, and two reads of one characteristic at once leave one of them unanswered.
    /// Waiting out the budget ends the join too, so the time is the assertion (rule 7).
    @Test("Try again ends the wait of the join it interrupted")
    func endsTheJoinOnTryAgain() async {
        let transport = StubBLETransport()
        let budget = Duration.seconds(20)
        let model = await unlockedModel(transport, timeout: budget)
        model.password = "hunter2"

        let start = ContinuousClock.now
        let join = Task { await model.join() }
        await waitUntil("the password is sent") {
            transport.writtenCommands.contains { $0.hasPrefix("WIFI_CONNECT_ENC") }
        }
        await waitUntil("the link listens") { transport.isObservingEvents }
        transport.emit(.disconnected(reason: nil, failure: .stalePairing))
        await waitUntil("the stale pairing is shown") { model.showsStalePairing }
        model.scanAgain()
        await join.value

        #expect(ContinuousClock.now - start < budget / 2)
        #expect(model.step == .scan)
    }
}
