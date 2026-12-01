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
    /// Whether `status` is the robot's own account, with the network by name: `GET
    /// /wifi/status` over HTTP, `WIFI_STATUS` over Bluetooth. The Bluetooth status
    /// characteristic says only that the robot is on some network.
    public let namesNetwork: Bool

    public init(
        status: WiFiStatus,
        address: String? = nil,
        reportsAddress: Bool = false,
        namesNetwork: Bool = false
    ) {
        self.status = status
        self.address = address
        self.reportsAddress = reportsAddress
        self.namesNetwork = namesNetwork
    }

    /// On a network, and on `ssid` when the reading names one. A robot that is still on
    /// the network it leaves reads as on a network too, so only the name can tell the two
    /// apart.
    func isOnNetwork(_ ssid: String?) -> Bool {
        guard status.mode == .wlan else { return false }
        guard let ssid, namesNetwork else { return true }
        return status.connected == ssid
    }

    /// The robot has stopped working on the join, and not on a network: it names a reason,
    /// or it said `busy` earlier in this join (`afterWork`). A failed join removes the
    /// network and raises the robot's own hotspot, and only then reads anything but `busy`.
    func endsInFailure(afterWork: Bool) -> Bool {
        guard namesNetwork, let mode = status.mode, mode != .busy, mode != .wlan else { return false }
        return status.error != nil || afterWork
    }
}

/// What a join is for, beyond "on some network".
public struct WiFiJoinTarget: Equatable, Sendable {
    /// The network asked for. Checked only against a reading that names the network.
    public var ssid: String
    /// The robot's address before the join, on a network it was already on. The status
    /// characteristic can go on reporting it after the robot has moved.
    public var previousAddress: String?
    /// How long the characteristic can lag: the robot refreshes it every 10 s
    /// (`update_network_status`).
    public var statusRefresh: Duration

    public init(ssid: String, previousAddress: String? = nil, statusRefresh: Duration = .seconds(10)) {
        self.ssid = ssid
        self.previousAddress = previousAddress
        self.statusRefresh = statusRefresh
    }
}

/// What a join has shown so far, one reading at a time.
struct WiFiJoinProgress {
    let target: WiFiJoinTarget?
    private(set) var last: WiFiJoinReading?
    private var sawWork = false
    /// When the robot first named the target network. An address it had before the join
    /// counts only one characteristic refresh after this: until then it can be stale.
    private var namedAt: ContinuousClock.Instant?

    init(target: WiFiJoinTarget?) {
        self.target = target
    }

    /// The outcome this reading settles, or nil to keep polling.
    mutating func record(_ reading: WiFiJoinReading, at now: ContinuousClock.Instant) -> WiFiJoinOutcome? {
        last = reading
        if reading.namesNetwork, reading.status.mode == .busy {
            sawWork = true
        }
        if reading.endsInFailure(afterWork: sawWork) {
            return .gaveUp(last: reading.status)
        }
        guard reading.isOnNetwork(target?.ssid) else { return nil }
        if reading.namesNetwork, namedAt == nil {
            namedAt = now
        }
        let address = trustedAddress(in: reading, at: now)
        guard address != nil || !reading.reportsAddress else { return nil }
        return .joined(reading.status, address: address)
    }

    /// At the end of the budget only the robot's own account makes a join: a reading that
    /// names the network asked for. The characteristic alone proves nothing, because it reads
    /// `CONNECTED` on the network the robot leaves, and on `usb0` alone.
    ///
    /// No address comes with it. The last reading's address did not count when it arrived,
    /// or the wait would have ended there, and no reading after it came to make it count.
    func outcomeAtDeadline() -> WiFiJoinOutcome {
        guard let last, last.namesNetwork, last.isOnNetwork(target?.ssid) else {
            return .gaveUp(last: last?.status)
        }
        return .joined(last.status, address: nil)
    }

    private func trustedAddress(in reading: WiFiJoinReading, at now: ContinuousClock.Instant) -> String? {
        guard let address = reading.address else { return nil }
        guard let target, address == target.previousAddress else { return address }
        guard let namedAt, namedAt.duration(to: now) >= target.statusRefresh else { return nil }
        return address
    }
}

public extension WiFiProvisioningTransport {
    /// The reading of a channel with no address to report. It names the network:
    /// `GET /wifi/status` carries `connected_network`.
    func joinReading() async throws -> WiFiJoinReading {
        try await WiFiJoinReading(status: wifiStatus(), namesNetwork: true)
    }
}
