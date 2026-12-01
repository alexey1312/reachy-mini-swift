import Foundation
@testable import ReachyKit
import Testing

/// `WIFI_STATUS` is one notification, so a long reply arrives cut. The robot writes
/// `mode` and `connected` first and `error` last (`_wifi_status`).
@Suite("WIFI_STATUS replies")
struct WiFiStatusReplyTests {
    @Test("a whole reply reads as itself")
    func readsAWholeReply() {
        let status = WiFiStatusReply.status(
            in: #"{"mode":"wlan","connected":"Home","known":["Home","Office"],"error":null}"#
        )

        #expect(status == WiFiStatus(mode: .wlan, connected: "Home", known: ["Home", "Office"], error: nil))
    }

    /// A list cut short would read as a robot that forgot the rest of it.
    @Test("a reply cut in the saved list keeps where the robot is, and drops the list")
    func dropsACutList() {
        let status = WiFiStatusReply.status(in: #"{"mode":"hotspot","connected":"Hotspot","known":["Home","Off"#)

        #expect(status == WiFiStatus(mode: .hotspot, connected: "Hotspot", known: nil, error: nil))
    }

    @Test("a reason cut short is kept, and says it is cut")
    func keepsACutReason() {
        let status = WiFiStatusReply.status(
            in: #"{"mode":"hotspot","connected":"Hotspot","known":[],"error":"Connection activation failed: Secr"#
        )

        #expect(status?.error == "Connection activation failed: Secr…")
        #expect(status?.mode == .hotspot)
    }

    @Test("escapes in a cut reply read as what they stand for")
    func unescapesACutReply() {
        let status = WiFiStatusReply.status(
            in: #"{"mode":"wlan","connected":"Le \"Café\" \\ 5G","known":["Le"#
        )

        #expect(status?.connected == #"Le "Café" \ 5G"#)
    }

    @Test("an escape the cut split in two is dropped")
    func dropsASplitEscape() {
        let status = WiFiStatusReply.status(in: #"{"mode":"hotspot","connected":null,"error":"line one\"#)

        #expect(status?.connected == nil)
        #expect(status?.error == "line one…")
    }

    @Test("a reply cut before the network is named is not read at all")
    func refusesAReplyCutTooEarly() {
        #expect(WiFiStatusReply.status(in: #"{"mode":"wlan","connected":"Ho"#) == nil)
        #expect(WiFiStatusReply.status(in: "OK: working") == nil)
    }
}

@MainActor
@Suite("BLE link — Wi-Fi status")
struct BLELinkWiFiStatusTests {
    private static func robot(networkStatus: String = "CONNECTED [wlan0] 192.168.1.42") -> FakeBLETransport {
        let transport = FakeBLETransport()
        transport.characteristicValues = [
            .hardwareID: "a1b2c3d4e5f60718",
            .networkStatus: networkStatus,
        ]
        return transport
    }

    @Test(
        "a join reading takes the robot's own account, and the address off the characteristic",
        .timeLimit(.minutes(1))
    )
    func joinReadingNamesTheNetwork() async throws {
        let transport = Self.robot()
        transport.script("WIFI_STATUS", read: BLEReply.workingAck, notify: #"{"mode":"busy","connected":null}"#)
        let provisioning = BLEProvisioningTransport(pump: BLECommandPump(transport: transport), transport: transport)

        let reading = try await provisioning.joinReading()

        #expect(reading.namesNetwork)
        #expect(reading.status.mode == .busy)
        #expect(reading.address == "192.168.1.42")
    }

    /// The Bluetooth service answers for a daemon it cannot reach, with no mode.
    @Test(
        "a daemon that did not answer gives no account, and the characteristic stands in",
        .timeLimit(.minutes(1))
    )
    func joinReadingFallsBackToTheCharacteristic() async throws {
        let transport = Self.robot()
        transport.script(
            "WIFI_STATUS",
            read: BLEReply.workingAck,
            notify: #"{"mode":null,"connected":null,"error":"daemon_unreachable"}"#
        )
        let provisioning = BLEProvisioningTransport(pump: BLECommandPump(transport: transport), transport: transport)

        let reading = try await provisioning.joinReading()

        #expect(reading.namesNetwork == false)
        #expect(reading.status.mode == .wlan)
        #expect(reading.status.error == nil)
    }

    @Test("reading the status fills in the network, the saved list and the address", .timeLimit(.minutes(1)))
    func refreshesTheStatus() async {
        let transport = Self.robot()
        transport.script(
            "WIFI_STATUS",
            read: BLEReply.workingAck,
            notify: #"{"mode":"wlan","connected":"Home","known":["Home","Office"],"error":null}"#
        )
        let link = BLELink(transport: transport)

        let reported = await link.refreshWiFiStatus()

        #expect(reported)
        #expect(link.networkStatus?.connected == "Home")
        #expect(link.savedNetworks == ["Home", "Office"])
        #expect(link.robotAddress == "192.168.1.42")
    }

    /// The robot's 300 s ran out. The mirror follows, so a screen asks for the code
    /// instead of sending again.
    @Test("a command refused for want of a session drops the PIN mirror", .timeLimit(.minutes(1)))
    func dropsThePinOnARefusal() async {
        let transport = Self.robot()
        transport.script("PIN_AB12C", read: "OK: Connected")
        transport.script("WIFI_SCAN", read: "ERROR: Not connected. Please authenticate first.")
        let link = BLELink(transport: transport)
        _ = await link.authenticate("AB12C")
        #expect(link.pin.isAuthenticated())

        let scanned = await link.refreshNetworks()

        #expect(scanned == false)
        #expect(link.pin.isAuthenticated() == false)
    }
}
