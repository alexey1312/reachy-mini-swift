import Foundation
import ReachyJSON

/// Provisioning over Bluetooth, which is the only channel that works before the robot
/// is on any network at all.
public struct BLEProvisioningTransport: WiFiProvisioningTransport {
    private let pump: BLECommandPump
    private let transport: any BLETransport

    public init(pump: BLECommandPump, transport: any BLETransport) {
        self.pump = pump
        self.transport = transport
    }

    public func provisioningKey() async throws -> WiFiProvisioningKey {
        let json = try await pump.send(.wifiKeyExchange).value()
        return try JSONCodec.daemon.decode(WiFiProvisioningKey.self, from: Data(json.utf8))
    }

    public func scanNetworks() async throws -> [String] {
        let reply = try await pump.send(.wifiScan).value()
        return WiFiScanResult.networks(in: reply)
    }

    public func connectSealed(_ payload: SealedWiFiCredentials) async throws {
        _ = try await pump.send(.wifiConnectSealed(json: payload.jsonString())).value()
    }

    /// Read straight off the status characteristic rather than sent as `WIFI_STATUS`:
    /// it needs no PIN session, costs one ATT read instead of a proxied round trip that
    /// answers twice, and carries exactly the live address a two-second poll is after.
    public func wifiStatus() async throws -> WiFiStatus {
        try await networkStatus().status
    }

    /// One poll of a join: the robot's own account where its daemon gives one, and the
    /// address off the characteristic.
    ///
    /// `WIFI_STATUS` names the network, reads `busy` while `nmcli` works, and carries the
    /// reason when the join fails. The characteristic says only that the robot is on some
    /// network — the one it is leaving reads the same — so without the first, the second
    /// is all there is, and the wait goes on the mode alone as before.
    public func joinReading() async throws -> WiFiJoinReading {
        let reading = try await networkStatus()
        guard let reported = try? await reportedStatus() else {
            return WiFiJoinReading(status: reading.status, address: reading.lanAddress, reportsAddress: true)
        }
        return WiFiJoinReading(
            status: reported,
            address: reading.lanAddress,
            reportsAddress: true,
            namesNetwork: true
        )
    }

    /// `WIFI_STATUS`, sent as a command rather than read off the characteristic: the
    /// robot's own account of its Wi-Fi, with the network by name, the networks it has
    /// saved (inside a PIN session only) and the reason its last join failed.
    ///
    /// Nil when the daemon behind the Bluetooth service did not answer — the reply then
    /// has no mode — and when the reply could not be read at all. A reply too long for
    /// one notification arrives cut, and keeps what came before the cut
    /// (`WiFiStatusReply`).
    public func reportedStatus() async throws -> WiFiStatus? {
        let reply = try await pump.send(.wifiStatus).value()
        guard let status = WiFiStatusReply.status(in: reply), status.mode != nil else { return nil }
        return status
    }

    /// The networks the robot has saved. Nil outside a PIN session, where the robot leaves
    /// the list out, and when the reply arrived cut before the list ended.
    public func savedNetworks() async throws -> [String]? {
        try await reportedStatus()?.known
    }

    /// The characteristic's own reading, which carries the live address that
    /// `WiFiStatus` cannot promise for both channels.
    public func networkStatus() async throws -> WiFiNetworkStatus {
        let raw = try await transport.read(.networkStatus)
        guard let text = String(bytes: raw, encoding: .utf8),
              let status = WiFiNetworkStatus(parsing: text)
        else {
            throw BLECommandError.other("The robot reported a network status this app could not read.")
        }
        return status
    }
}
