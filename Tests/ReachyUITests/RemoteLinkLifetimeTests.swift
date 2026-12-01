import ReachyKit
@testable import ReachyUI
import Testing

@Suite("Remote link lifetime")
struct RemoteLinkLifetimeTests {
    private let identity = RobotIdentity(
        hardwareID: "hw-1",
        name: "Reachy Mini",
        daemonVersion: "1.9.0"
    )

    @Test("a LAN session never retains a relay link")
    func releasesForLAN() {
        #expect(!RemoteLinkLifetime.shouldKeepAlive(
            isRemote: false,
            phase: .connected(identity)
        ))
    }

    @Test("recoverable remote phases retain the relay link")
    func retainsThroughRecoverablePhases() {
        let phases: [RobotSession.ConnectionPhase] = [
            .connecting(.handshaking),
            .connecting(.checkingBackend(identity)),
            .connecting(.backendUnavailable(identity, daemonMessage: nil)),
            .connected(identity),
            .unreachable(identity),
        ]

        for phase in phases {
            #expect(RemoteLinkLifetime.shouldKeepAlive(isRemote: true, phase: phase))
        }
    }

    /// A robot that only a reflash or the desktop app can bring up to date leaves
    /// nothing for the link to carry.
    @Test("terminal remote phases release the relay link")
    func releasesAfterTerminalPhases() {
        let flasher = DaemonUpdateRequirement(
            reported: "1.8.0",
            minimum: "1.9.0",
            canSelfUpdate: false,
            needsFlasher: true
        )
        let lite = DaemonUpdateRequirement(reported: "1.8.0", minimum: "1.9.0", canSelfUpdate: false)
        let phases: [RobotSession.ConnectionPhase] = [
            .idle,
            .connecting(.needsDaemonUpdate(identity, flasher)),
            .connecting(.needsDaemonUpdate(identity, lite)),
            .connecting(.failed(.backend, message: "offline")),
        ]

        for phase in phases {
            #expect(!RemoteLinkLifetime.shouldKeepAlive(isRemote: true, phase: phase))
        }
    }

    /// A Wireless on daemon 1.8.2 or later updates over the link's own data channel, so
    /// the gate keeps the link while the update runs and while the robot restarts.
    @Test("the update gate keeps the relay link for a robot that can update itself")
    func retainsBehindTheUpdateGate() {
        let update = DaemonUpdateRequirement(reported: "1.8.4", minimum: "1.9.0", canSelfUpdate: true)

        #expect(RemoteLinkLifetime.shouldKeepAlive(
            isRemote: true,
            phase: .connecting(.needsDaemonUpdate(identity, update))
        ))
        #expect(!RemoteLinkLifetime.shouldKeepAlive(
            isRemote: false,
            phase: .connecting(.needsDaemonUpdate(identity, update))
        ))
    }
}
