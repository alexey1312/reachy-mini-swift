import Foundation

/// One poll of a join in progress: what the robot reports, and where it is on the network
/// it joined, when the channel can say.
public struct WiFiJoinReading: Equatable, Sendable {
    public let status: WiFiStatus
    /// The robot's address on the joined network. Nil until DHCP gives it one.
    public let address: String?
    /// Whether this channel carries an address at all. `GET /wifi/status` has none, so a
    /// join over HTTP has no address to wait for. The Bluetooth status characteristic has.
    public let reportsAddress: Bool

    public init(status: WiFiStatus, address: String? = nil, reportsAddress: Bool = false) {
        self.status = status
        self.address = address
        self.reportsAddress = reportsAddress
    }

    /// On the network, and with an address there if the channel reports one.
    var isComplete: Bool {
        status.mode == .wlan && (address != nil || !reportsAddress)
    }
}

public extension WiFiProvisioningTransport {
    /// The reading of a channel with no address to report.
    func joinReading() async throws -> WiFiJoinReading {
        try await WiFiJoinReading(status: wifiStatus())
    }
}
