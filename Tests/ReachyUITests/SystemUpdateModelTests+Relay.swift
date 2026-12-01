import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// A relayed Wireless as the model meets it through the session: no address, its log
/// from the relay, and a channel that is gone once the robot restarts.
private final class RelayModelStub: RobotAPIClient, RelayDaemonUpdateClient, @unchecked Sendable {
    private let lock = NSLock()
    private var version = "1.14.0"
    private var starts: [Bool] = []
    private let startError: Error?
    let isWirelessRobot = true

    init(startError: Error? = nil) {
        self.startError = startError
    }

    var startedPreReleaseFlags: [Bool] {
        lock.withLock { starts }
    }

    func handshake() async throws -> RobotConnection.Handshake {
        let version = lock.withLock { version }
        return .init(
            identity: RobotIdentity(hardwareID: "hw-relay", name: "kitchen", daemonVersion: version),
            status: .preview(state: .running, wirelessVersion: false, version: version),
            supportsRename: false
        )
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        .preview(state: .running, wirelessVersion: false, version: lock.withLock { version })
    }

    func wakeUp() async throws -> String {
        ""
    }

    func gotoSleep() async throws -> String {
        ""
    }

    func availableUpdate(preRelease _: Bool) async throws -> DaemonUpdateAvailability {
        .available(current: lock.withLock { version }, latest: "1.15.1")
    }

    func startUpdate(preRelease: Bool) async throws -> String {
        if let startError {
            throw startError
        }
        lock.withLock { starts.append(preRelease) }
        return "relay-update-1"
    }

    /// The channel closed with the restart, so the relay can no longer say anything.
    func updateInfo(jobID _: String) async throws -> DaemonUpdateJob {
        throw RemoteControlChannel.Failure.closed
    }

    func updateLog(jobID _: String) async -> AsyncStream<UpdateLogEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: UpdateLogEvent.self)
        continuation.yield(.line("Updating daemon venv..."))
        continuation.yield(.closed)
        continuation.finish()
        return stream
    }

    /// The robot is back on the new version when the channel opens again.
    func awaitReturn(within _: Duration) async -> Bool {
        lock.withLock { version = "1.15.1" }
        return true
    }

    func noteReturn(version _: String?) async {}
}

/// The relay's half of the model's suite. Nothing here is stubbed in the model: the log
/// and the return go through the session's own relay path, which is what this pins.
@MainActor
extension SystemUpdateModelTests {
    private func relayModel(_ client: RelayModelStub) async -> SystemUpdateModel {
        let session = RobotSession { _ in throw ReachyKitError.wirelessFeaturesUnavailable }
        await session.connect(using: client)
        return SystemUpdateModel(session: session, jobPollInterval: .zero, notify: { _ in })
    }

    @Test("over the relay the update follows the robot's log and its return")
    func relayUpdateRunsToTheNewVersion() async {
        let client = RelayModelStub()
        let model = await relayModel(client)

        await model.check(preRelease: true)
        #expect(model.state == .available(current: "1.14.0", latest: "1.15.1"))
        await model.install(preRelease: true)

        #expect(model.state == .finished(version: "1.15.1"))
        #expect(model.log.entries.map(\.text) == ["Updating daemon venv..."])
        // Stable only over the relay, whatever the switch says.
        #expect(client.startedPreReleaseFlags == [false])
    }

    /// `start_update` checks PyPI on the robot. Its refusal is what the owner reads.
    @Test("over the relay the robot's refusal is the failure")
    func relayRefusalIsTheFailure() async {
        let model =
            await relayModel(RelayModelStub(startError: RemoteControlChannel.Failure.robot("No update available")))

        await model.check(preRelease: false)
        await model.install(preRelease: false)

        #expect(model.state == .failed("No update available"))
    }
}
