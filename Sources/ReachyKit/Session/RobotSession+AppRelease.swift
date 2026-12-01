import Foundation

public extension RobotSession {
    /// The app that holds the robot, read from the daemon now, once the parking after
    /// the last app has ended. For a caller that hands the robot to another source of
    /// commands.
    ///
    /// **A fresh reading, not `runningApp`.** The dock polls every 15 s while idle,
    /// and a widget or another device can start an app in between.
    ///
    /// **The parking after an app is waited for.** When an app lets go, this session
    /// parks the robot (`noteAppReleased`): a sleep it owes, or a return to zero. The
    /// slot clears before that motion ends, and a second source of commands that
    /// started then would drive the robot under it. An app can start during the
    /// parking, so the daemon is read again after it.
    ///
    /// Throws `notConnected` when the connection changed on the way: a disconnect
    /// clears `runningApp`, and that must not read as an app that let go.
    func appForHandover() async throws -> RobotAppStatus? {
        let attemptID = connectionAttemptID
        while true {
            try await refreshCurrentApp()
            try checkHandoverConnection(attemptID)
            guard runningApp?.isBusy != true, let parking = appLifecycle.parking else { return runningApp }
            await parking.value
            try checkHandoverConnection(attemptID)
            // The daemon accepts a return to zero before the head gets there.
            let deadline = ContinuousClock.now + configuration.moveCompletionTimeout
            while isRecentring {
                guard ContinuousClock.now < deadline else { throw ReachyKitError.moveBusy }
                try await Task.sleep(for: configuration.movePollInterval)
                try checkHandoverConnection(attemptID)
            }
            if appLifecycle.parking == parking {
                appLifecycle.parking = nil
            }
        }
    }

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
    /// **`approvedName` is the app the reader agreed to stop.** The daemon's stop
    /// names no app, so another app that replaced it since the question is not
    /// stopped: this throws `daemonBusy`, and the caller asks again.
    ///
    /// Answers whether the slot was seen clear, after the parking that follows
    /// (``appForHandover()``): `true` at once when no app holds the robot, `false`
    /// when `appStopTimeout` ran out with the app still named.
    func stopRunningAppAndWait(stopping approvedName: String?) async throws -> Bool {
        let attemptID = connectionAttemptID
        guard let status = try await appForHandover(), status.isBusy else { return true }
        if status.state != .stopping {
            guard status.app.name == approvedName else { throw ReachyKitError.daemonBusy }
            try await stopCurrentApp()
        }
        try checkHandoverConnection(attemptID)
        let released = await waitForRunningAppToStop()
        try checkHandoverConnection(attemptID)
        guard released else { return false }
        return try await appForHandover()?.isBusy != true
    }

    /// The same, for whatever app the session last read.
    func stopRunningAppAndWait() async throws -> Bool {
        try await stopRunningAppAndWait(stopping: runningApp?.app.name)
    }

    private func checkHandoverConnection(_ attemptID: UUID) throws {
        try Task.checkCancellation()
        guard connectionAttemptID == attemptID else { throw ReachyKitError.notConnected }
    }
}
