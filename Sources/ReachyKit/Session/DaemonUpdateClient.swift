import Foundation

/// The daemon's self-update surface.
///
/// Deliberately separate from `RobotAPIClient`: these routes are mounted only when
/// the daemon runs with `--wireless-version`, they sit outside the `/api` prefix, and
/// they are absent from `openapi.json` (the committed spec is generated without that
/// flag), so the generated client cannot reach them. Folding them into the connection
/// surface would also hand every existing test double three more methods to stub.
public protocol DaemonUpdateClient: Sendable {
    func availableUpdate(preRelease: Bool) async throws -> DaemonUpdateAvailability
    /// Returns the job id to follow over `UpdateLogStreamClient`.
    func startUpdate(preRelease: Bool) async throws -> String
    func updateInfo(jobID: String) async throws -> DaemonUpdateJob
}

/// Defaults keep test doubles focused on the behaviour they exercise.
public extension DaemonUpdateClient {
    func availableUpdate(preRelease _: Bool) async throws -> DaemonUpdateAvailability {
        throw URLError(.unsupportedURL)
    }

    func startUpdate(preRelease _: Bool) async throws -> String {
        throw URLError(.unsupportedURL)
    }

    func updateInfo(jobID _: String) async throws -> DaemonUpdateJob {
        throw URLError(.unsupportedURL)
    }
}

/// A transport that updates the robot over the data channel, not over `/update/*`.
///
/// The relay has no HTTP, so `RemoteRobotConnection` sends `start_update` and follows the
/// `update_progress` frames (`RelayUpdateLedger`). Three things differ from the LAN, and
/// this protocol carries them:
///
/// - **Which robot can update itself.** The relayed status says `wireless_version: false`,
///   because it gates `/wifi/*` and maintenance, which stay on the LAN. Central's listing
///   says which model the robot is (`meta.transport`), and that is `isWirelessRobot`.
/// - **The log.** It comes from the ledger, not from `/update/ws/logs`.
/// - **The return.** After the restart the data channel opens again on the same object,
///   so the session waits for it, then connects again through the normal path.
public protocol RelayDaemonUpdateClient: DaemonUpdateClient {
    /// Central lists the robot as a Wireless: `meta.transport == "wifi"`, which the daemon
    /// sends exactly when it runs with `--wireless-version`.
    var isWirelessRobot: Bool { get }
    /// The job's log so far, then live, then `.closed` when the job ends or the robot restarts.
    func updateLog(jobID: String) async -> AsyncStream<UpdateLogEvent>
    /// After the restart: keeps the camera probing, waits up to `budget` for the data
    /// channel, and forgets the cached version. False when the channel did not come back.
    func awaitReturn(within budget: Duration) async -> Bool
    /// Writes down how the return ended. Nil for a robot that did not connect again.
    func noteReturn(version: String?) async
}
