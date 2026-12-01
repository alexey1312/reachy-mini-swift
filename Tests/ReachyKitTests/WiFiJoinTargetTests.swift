import Foundation
@testable import ReachyKit
import Testing

/// A join from a robot that is already on a network. The status characteristic reads
/// `CONNECTED` before the robot has moved, so only the robot's own account — which names
/// the network — can say the join is done, and the old address can outlive the move.
@Suite("Wi-Fi join from a robot on a network")
struct WiFiJoinTargetTests {
    private static func named(
        _ mode: WiFiStatus.Mode,
        on network: String? = nil,
        address: String? = nil,
        error: String? = nil
    ) -> WiFiJoinReading {
        WiFiJoinReading(
            status: WiFiStatus(mode: mode, connected: network, error: error),
            address: address,
            reportsAddress: true,
            namesNetwork: true
        )
    }

    @Test("the robot is joined only once it names the network asked for", .timeLimit(.minutes(1)))
    func waitsForTheNetworkByName() async throws {
        let transport = FakeProvisioningTransport()
        transport.scriptedReadings = [
            Self.named(.wlan, on: "Home", address: "192.168.1.42"),
            Self.named(.busy),
            Self.named(.wlan, on: "Office", address: "192.168.7.20"),
        ]

        let outcome = try await WiFiProvisioning.awaitJoin(
            of: WiFiJoinTarget(ssid: "Office", previousAddress: "192.168.1.42"),
            using: transport,
            timeout: .seconds(30),
            pollInterval: .milliseconds(1)
        )

        #expect(outcome == .joined(WiFiStatus(mode: .wlan, connected: "Office"), address: "192.168.7.20"))
        #expect(transport.statusReadCount == 3)
    }

    /// Waiting out the budget ends on this same outcome, so the time is the assertion.
    @Test("a failure the robot reports ends the wait at once, with its reason", .timeLimit(.minutes(1)))
    func endsOnAReportedFailure() async throws {
        let transport = FakeProvisioningTransport()
        let failure = Self.named(.hotspot, on: "Hotspot", error: "Secrets were required, but not provided.")
        transport.scriptedReadings = [Self.named(.busy), failure]

        let start = ContinuousClock.now
        let outcome = try await WiFiProvisioning.awaitJoin(
            of: WiFiJoinTarget(ssid: "Office"),
            using: transport,
            timeout: .seconds(30),
            pollInterval: .milliseconds(1)
        )
        let elapsed = ContinuousClock.now - start

        #expect(outcome == .gaveUp(last: failure.status))
        #expect(elapsed < .seconds(10))
        #expect(transport.statusReadCount == 2)
    }

    /// A cut reply can lose the reason. The hotspot after `busy` still says the join failed,
    /// while a hotspot before any `busy` is only a robot that has not started yet.
    @Test("a robot back on its hotspot after working has failed, with a reason or not", .timeLimit(.minutes(1)))
    func endsOnTheHotspotAfterWork() async throws {
        let transport = FakeProvisioningTransport()
        transport.scriptedReadings = [Self.named(.hotspot), Self.named(.busy), Self.named(.hotspot)]

        let outcome = try await WiFiProvisioning.awaitJoin(
            of: WiFiJoinTarget(ssid: "Office"),
            using: transport,
            timeout: .seconds(30),
            pollInterval: .milliseconds(1)
        )

        #expect(outcome == .gaveUp(last: WiFiStatus(mode: .hotspot, connected: nil)))
        #expect(transport.statusReadCount == 3)
    }

    @Test("a new address counts at once, and the old one does not", .timeLimit(.minutes(1)))
    func takesTheNewAddress() async throws {
        let transport = FakeProvisioningTransport()
        transport.scriptedReadings = [
            Self.named(.wlan, on: "Office", address: "192.168.1.42"),
            Self.named(.wlan, on: "Office", address: "192.168.7.20"),
        ]

        let outcome = try await WiFiProvisioning.awaitJoin(
            of: WiFiJoinTarget(ssid: "Office", previousAddress: "192.168.1.42", statusRefresh: .seconds(30)),
            using: transport,
            timeout: .seconds(30),
            pollInterval: .milliseconds(1)
        )

        #expect(outcome == .joined(WiFiStatus(mode: .wlan, connected: "Office"), address: "192.168.7.20"))
        #expect(transport.statusReadCount == 2)
    }

    /// Two networks on one router give the robot the same address. It counts once the
    /// characteristic has had time to refresh, and not before (rule 7: the time is the check).
    @Test("the old address counts once the status has had time to refresh", .timeLimit(.minutes(1)))
    func takesTheOldAddressAfterARefresh() async throws {
        let transport = FakeProvisioningTransport()
        transport.scriptedReadings = [Self.named(.wlan, on: "Office", address: "192.168.1.42")]
        let refresh = Duration.milliseconds(200)

        let start = ContinuousClock.now
        let outcome = try await WiFiProvisioning.awaitJoin(
            of: WiFiJoinTarget(ssid: "Office", previousAddress: "192.168.1.42", statusRefresh: refresh),
            using: transport,
            timeout: .seconds(30),
            pollInterval: .milliseconds(5)
        )
        let elapsed = ContinuousClock.now - start

        #expect(outcome == .joined(WiFiStatus(mode: .wlan, connected: "Office"), address: "192.168.1.42"))
        #expect(elapsed >= refresh)
        #expect(transport.statusReadCount > 1)
    }

    /// Without the robot's own account the characteristic is all there is, and a robot still
    /// on the network it leaves reads the same as one on the new network. Only a new address
    /// tells them apart, so the old one at the end of the budget is not a join.
    @Test("a reading that names no network is not a join at the deadline", .timeLimit(.minutes(1)))
    func doesNotJoinOnTheModeAlone() async throws {
        let transport = FakeProvisioningTransport()
        transport.scriptedReadings = [
            WiFiJoinReading(
                status: WiFiStatus(mode: .wlan, connected: nil),
                address: "192.168.1.42",
                reportsAddress: true
            ),
        ]

        let outcome = try await WiFiProvisioning.awaitJoin(
            of: WiFiJoinTarget(ssid: "Office", previousAddress: "192.168.1.42", statusRefresh: .zero),
            using: transport,
            timeout: .milliseconds(100),
            pollInterval: .milliseconds(5)
        )

        #expect(outcome == .gaveUp(last: WiFiStatus(mode: .wlan, connected: nil)))
    }

    /// The robot names the network at once, while the characteristic still shows the old
    /// address. A refresh later, no reading came to say whether the address changed.
    @Test("the old address does not count at the deadline without a reading after the refresh", .timeLimit(.minutes(1)))
    func doesNotTrustTheOldAddressWithoutAFreshReading() async throws {
        let transport = FakeProvisioningTransport()
        transport.scriptedReadings = [Self.named(.wlan, on: "Office", address: "192.168.1.42")]
        transport.failsAfterScript = true

        let outcome = try await WiFiProvisioning.awaitJoin(
            of: WiFiJoinTarget(ssid: "Office", previousAddress: "192.168.1.42", statusRefresh: .milliseconds(20)),
            using: transport,
            timeout: .milliseconds(200),
            pollInterval: .milliseconds(5)
        )

        #expect(outcome == .joined(WiFiStatus(mode: .wlan, connected: "Office"), address: nil))
        #expect(transport.statusReadCount == 1)
    }
}
