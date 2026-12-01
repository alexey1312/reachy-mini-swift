import Foundation

/// What the robot's update over the relay needs beyond the data channel.
///
/// The defaults are the app's: PyPI on the shared session, the app's connection journal,
/// and nothing for the camera. `RemoteRobotLink` names the camera, because it is the one
/// place that holds both the camera and this client. A test names a journal of its own and
/// a short watch.
public struct RelayUpdateSupport: Sendable {
    /// Where the newest stable release is read.
    public var releases: PyPIReleases
    /// Where each step of the update is written down.
    public var note: @Sendable (String) async -> Void
    /// Called with the restart budget when the robot restarts: the camera then keeps its
    /// probes going past their limit (`CameraSession.extendRecovery(for:)`).
    public var expectRestart: @Sendable (Duration) async -> Void
    /// How often the data channel is asked whether it is still open, during the job and
    /// during the wait for the robot's return.
    public var channelWatchInterval: Duration

    public init(
        releases: PyPIReleases = PyPIReleases(),
        note: (@Sendable (String) async -> Void)? = nil,
        expectRestart: @escaping @Sendable (Duration) async -> Void = { _ in },
        channelWatchInterval: Duration = .seconds(1)
    ) {
        self.releases = releases
        self.note = note ?? { await ConnectionJournal.shared.note($0) }
        self.expectRestart = expectRestart
        self.channelWatchInterval = channelWatchInterval
    }
}

/// The robot's own software update over the data channel (daemon 1.8.2,
/// pollen-robotics/reachy_mini#1208).
///
/// The LAN asks `/update/available`, starts `/update/start` and follows `/update/ws/logs`.
/// The relay has none of them:
///
/// - **There is no verb that asks.** `availableUpdate` compares a fresh `get_version` with
///   the newest stable release on PyPI (`PyPIReleases`). The robot still has the last
///   word: `start_update` checks PyPI itself and refuses with "No update available".
/// - **There is no job id.** The ledger listens before `start_update` is sent, and the id
///   is this device's own.
/// - **Stable releases only.** `pre_release` is always false in this first version, so
///   `RobotSession` draws the pre-release switch off over the relay.
///
/// A Lite robot is refused before anything is sent: the daemon would refuse it too
/// ("start_update is only supported on Reachy Mini Wireless").
extension RemoteRobotConnection: RelayDaemonUpdateClient {
    /// The daemon checks PyPI before it answers, with a 5 s timeout on each request.
    static let startUpdateTimeout: Duration = .seconds(30)

    public nonisolated var isWirelessRobot: Bool {
        transport == .wifi
    }

    public func availableUpdate(preRelease _: Bool) async throws -> DaemonUpdateAvailability {
        guard isWirelessRobot else { throw ReachyKitError.wirelessFeaturesUnavailable }
        let current = try await freshVersion()
        let latest = try await updateSupport.releases.latestStable()
        await note(
            "The update check over the relay: the robot runs \(current), "
                + "and the newest stable release on PyPI is \(latest)."
        )
        return PyPIReleases.isNewer(latest, than: current)
            ? .available(current: current, latest: latest)
            : .upToDate(current: current)
    }

    /// Returns a job id that this device made. `preRelease` is not sent: the relay offers
    /// stable releases only.
    public func startUpdate(preRelease _: Bool) async throws -> String {
        guard isWirelessRobot else { throw ReachyKitError.wirelessFeaturesUnavailable }
        // Before the command: the job's first lines can arrive before its ack.
        await updates.listen(to: control)
        do {
            // Only on a channel that is open now. A send that waited for the next peer
            // could go out after the reply budget, when this device has already reported
            // a failure, and the robot would install and restart with nobody following it.
            try await control.perform(
                "start_update",
                payload: ["pre_release": .bool(false)],
                timeout: Self.startUpdateTimeout,
                onlyIfOpen: true
            )
        } catch {
            await updates.discard()
            await note("The robot did not start the update over the relay: \(RobotSession.describe(error))")
            throw error
        }
        let jobID = "relay-update-\(UUID().uuidString)"
        await updates.begin(jobID, every: updateSupport.channelWatchInterval) { [control] in
            await control.isChannelOpen
        }
        await note("The robot started the update over the relay. It installs the newest stable release, then restarts.")
        return jobID
    }

    /// Throws when the channel ended or lost its peer since the job began: the restart,
    /// which the model reads as the ordinary end of an update.
    public func updateInfo(jobID: String) async throws -> DaemonUpdateJob {
        if await !control.isChannelOpen {
            await updates.channelLost()
        }
        return try await updates.job(jobID)
    }

    public func updateLog(jobID: String) async -> AsyncStream<UpdateLogEvent> {
        await updates.log(of: jobID)
    }

    /// The data channel is the same object after the restart: the camera attaches the new
    /// peer's channel to it. So this waits for it to open, and the session then connects
    /// again through its normal path.
    public func awaitReturn(within budget: Duration) async -> Bool {
        let seconds = budget.components.seconds
        await note("The robot restarts to finish its update. The app waits up to \(seconds) s for it over the relay.")
        await updateSupport.expectRestart(budget)
        let start = ContinuousClock.now
        while await !control.isChannelOpen {
            guard ContinuousClock.now - start < budget else {
                await note("The robot did not come back over the relay in \(seconds) s.")
                return false
            }
            guard await (try? Task.sleep(for: updateSupport.channelWatchInterval)) != nil else { return false }
        }
        forgetIdentity()
        let elapsed = (ContinuousClock.now - start).components.seconds
        await note("The data channel is open again after \(elapsed) s. The app reads the robot's version again.")
        return true
    }

    public func noteReturn(version: String?) async {
        await note(
            version.map { "After the update the robot runs \($0)." }
                ?? "The app could not connect to the robot again after the update."
        )
    }

    private func note(_ text: String) async {
        await updateSupport.note(text)
    }
}
