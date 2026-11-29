import Foundation
@testable import ReachyKit
import Testing

@MainActor
private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
    for _ in 0 ..< 1000 {
        if condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(2))
    }
    Issue.record("\(what) never happened")
}

@MainActor
@Suite("BLE link")
struct BLELinkTests {
    private static func robot() -> FakeBLETransport {
        let transport = FakeBLETransport()
        transport.characteristicValues = [
            .hardwareID: "a1b2c3d4e5f60718",
            .networkStatus: "HOTSPOT [wlan0] 10.42.0.1",
        ]
        return transport
    }

    /// The hardware id is the join key between the robot just provisioned and the one
    /// that shows up on the LAN a minute later, so connecting has to collect it.
    @Test("connecting collects the identity and where the robot currently is", .timeLimit(.minutes(1)))
    func collectsIdentityOnConnect() async {
        let session = BLELink(transport: Self.robot())

        let connected = await session.connect(to: UUID())

        #expect(connected)
        #expect(session.phase == .connected)
        #expect(session.hardwareID == "a1b2c3d4e5f60718")
        #expect(session.networkStatus?.mode == .hotspot)
        #expect(session.robotAddress == "10.42.0.1")
    }

    @Test("a wrong PIN spends one of the three free attempts", .timeLimit(.minutes(1)))
    func countsWrongPins() async {
        let transport = Self.robot()
        transport.script("PIN_00000", read: "ERROR: Incorrect PIN")
        let session = BLELink(transport: transport)

        let accepted = await session.authenticate("00000")

        #expect(accepted == false)
        #expect(session.pin.attemptsBeforeLockout == 2)
        #expect(session.pin.isAuthenticated() == false)
    }

    /// The throttle is global to the robot and may already have been advanced by another
    /// phone, so its own figure wins over anything counted here. While it runs the robot
    /// does not even compare the PIN, which is why the next attempt is not worth sending.
    @Test("the robot's own lockout is believed and stops the next attempt", .timeLimit(.minutes(1)))
    func honoursTheReportedLockout() async {
        let transport = Self.robot()
        transport.script("PIN_00000", read: "ERROR: Too many attempts. Try again in 40s.")
        let session = BLELink(transport: transport)

        _ = await session.authenticate("00000")
        #expect(session.pin.lockoutRemaining() != nil)

        let sent = transport.writtenCommands.count
        let retried = await session.authenticate("AB12C")

        #expect(retried == false)
        #expect(transport.writtenCommands.count == sent)
    }

    @Test("a dropped link takes the PIN with it", .timeLimit(.minutes(1)))
    func losesThePinOnDisconnect() async throws {
        let transport = Self.robot()
        transport.script("PIN_AB12C", read: "OK: Connected")
        let session = BLELink(transport: transport)
        _ = await session.connect(to: UUID())
        _ = await session.authenticate("AB12C")
        #expect(session.pin.isAuthenticated())

        try await waitUntil("the session subscribes") { transport.isObservingEvents }
        transport.emit(.disconnected(reason: "The robot went out of range."))
        try await waitUntil("the drop is noticed") { session.phase != .connected }

        #expect(session.pin.isAuthenticated() == false)
        // Nothing can be sealed without the PIN, so this must refuse rather than send a
        // payload the robot would reject.
        await #expect(throws: BLECommandError.notAuthenticated) {
            _ = try await session.join(ssid: "Home", password: "hunter2")
        }
    }

    /// A scan in a busy building comes back cut mid-name. The names that survived are
    /// still worth offering — and the ones that did not are why the screen also needs a
    /// manual entry row.
    @Test("a scan cut short still fills the list", .timeLimit(.minutes(1)))
    func acceptsTruncatedScans() async {
        let transport = Self.robot()
        transport.script("WIFI_SCAN", read: BLEReply.workingAck, notify: #"["Home","Cafe","Offi"#)
        let session = BLELink(transport: transport)

        let scanned = await session.refreshNetworks()

        #expect(scanned)
        #expect(session.networks == ["Home", "Cafe"])
    }

    /// The robot was reset, and the phone still keeps the old keys. Nothing on this side can
    /// clear that, so the link names it rather than passing the system's sentence along.
    @Test("a stale pairing on connect is named, and the next scan clears it", .timeLimit(.minutes(1)))
    func namesAStalePairingOnConnect() async {
        let transport = Self.robot()
        transport.connectError = BLETransportError.stalePairing
        let session = BLELink(transport: transport)

        let connected = await session.connect(to: UUID())

        #expect(connected == false)
        #expect(session.pairingIsStale)
        #expect(session.phase == .failed(BLETransportError.stalePairing.errorDescription ?? ""))

        session.startScan()

        #expect(session.pairingIsStale == false)
    }

    /// iOS usually says so just after the connection came up, as the reason for a drop.
    @Test("a drop that names a stale pairing raises it", .timeLimit(.minutes(1)))
    func namesAStalePairingOnDisconnect() async throws {
        let transport = Self.robot()
        let session = BLELink(transport: transport)
        _ = await session.connect(to: UUID())
        #expect(session.pairingIsStale == false)

        try await waitUntil("the session subscribes") { transport.isObservingEvents }
        transport.emit(.disconnected(reason: nil, failure: .stalePairing))
        try await waitUntil("the stale pairing is noticed") { session.pairingIsStale }

        #expect(session.phase != .connected)
    }

    /// Inside the PIN session `WIFI_STATUS` lists what the robot has saved, which is what
    /// lets a saved network go without a password.
    @Test("the saved networks come from WIFI_STATUS", .timeLimit(.minutes(1)))
    func readsTheSavedNetworks() async {
        let transport = Self.robot()
        transport.script(
            "WIFI_STATUS",
            read: BLEReply.workingAck,
            notify: #"{"mode":"hotspot","connected":null,"known":["Home","Cafe"],"error":null}"#
        )
        let session = BLELink(transport: transport)

        let read = await session.refreshSavedNetworks()

        #expect(read)
        #expect(session.savedNetworks == ["Home", "Cafe"])
    }

    /// Outside the PIN session the robot leaves `known` out, and that is not an empty list.
    @Test("a status without the list leaves the saved networks unknown", .timeLimit(.minutes(1)))
    func toleratesAStatusWithoutTheList() async {
        let transport = Self.robot()
        transport.script(
            "WIFI_STATUS",
            read: BLEReply.workingAck,
            notify: #"{"mode":"hotspot","connected":null,"error":null}"#
        )
        let session = BLELink(transport: transport)

        let read = await session.refreshSavedNetworks()

        #expect(read == false)
        #expect(session.savedNetworks == nil)
    }

    /// One read gives both, so the address always belongs to the mode beside it.
    @Test("the Bluetooth join reading takes wlan0's address and no other", .timeLimit(.minutes(1)))
    func readsTheJoinAddressOffWlan0() async throws {
        let transport = Self.robot()
        let pump = BLECommandPump(transport: transport)
        let provisioning = BLEProvisioningTransport(pump: pump, transport: transport)

        transport.characteristicValues[.networkStatus] = "CONNECTED [usb0] 192.168.7.2"
        let pending = try await provisioning.joinReading()
        transport.characteristicValues[.networkStatus] = "CONNECTED [wlan0] 192.168.1.42 ; [usb0] 192.168.7.2"
        let joined = try await provisioning.joinReading()

        #expect(pending.status.mode == .wlan)
        #expect(pending.reportsAddress)
        #expect(pending.address == nil)
        #expect(joined.address == "192.168.1.42")
    }
}
