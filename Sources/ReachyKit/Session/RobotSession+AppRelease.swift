import Foundation

public extension RobotSession {
    /// Stops the app that holds the robot and waits until the daemon stops naming
    /// it, for a caller that reports a refusal itself.
    ///
    /// `releaseRunningApp()` is the same stop and the same wait for the power
    /// ladder, and it files a refusal on `robotError`, which holds connection and
    /// power alone (`ReachyUI/AGENTS.md`, "Errors"). Any other screen reports the
    /// refusal in a slot of its own, so this throws it. The wait is the ladder's,
    /// for the reason that function gives: a 200 from `stop-current-app` is not the
    /// app letting go, and a motion sent over the daemon's return to zero is a
    /// second motion on one robot.
    ///
    /// **An app that is already stopping is waited for, and not stopped again.**
    /// The daemon refuses a second stop with 400 while the first one runs
    /// (`apps/manager.py:275`), and nobody has to decide to stop an app that is on
    /// its way out. The ladder still sends that stop and files the 400; that is
    /// left as it is.
    ///
    /// Answers whether the slot was seen clear: `true` at once when no app holds the
    /// robot, `false` when `appStopTimeout` ran out with the app still named.
    func stopRunningAppAndWait() async throws -> Bool {
        guard let status = runningApp, status.isBusy else { return true }
        if status.state != .stopping {
            try await stopCurrentApp()
        }
        return await waitForRunningAppToStop()
    }
}
