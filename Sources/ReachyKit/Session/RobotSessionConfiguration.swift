import Foundation

/// Every duration and count `RobotSession` runs on, and what fixes each one.
///
/// In a file of its own for the reason `RunningAppModel.Configuration` is:
/// `RobotSession` reached SwiftLint's length limit, and this is the half that is
/// values rather than behaviour — twelve budgets, none of which does anything.
/// `RobotPower`, `RobotAppRelease` and every intent-side protocol take one too, so
/// it is also the piece with the most readers outside the session.
///
/// A nested type does not inherit the enclosing class's `@MainActor`, in an
/// extension or in the body, which is what lets a nonisolated `RobotPower` hold one.
public extension RobotSession {
    struct Configuration: Sendable {
        /// Upstream polls every 3 s (5 s over robot Wi-Fi).
        public var pollInterval: Duration = .seconds(3)
        /// Consecutive successful probes required to leave `.unreachable`.
        public var requiredConsecutiveSuccesses = 2
        /// Move task polling is intentionally cheaper than rendering/state streaming.
        public var movePollInterval: Duration = .milliseconds(500)
        /// Upstream waits this long for a wake/sleep animation before moving on.
        public var moveCompletionTimeout: Duration = .seconds(10)
        /// How long the robot takes to walk back to its zero pose after a move.
        ///
        /// Seconds rather than a `Duration` because `/api/move/goto` takes a number
        /// of seconds and this value is passed through to it unchanged. Long enough
        /// not to snap out of a dance, short enough that the next tap is not left
        /// waiting on it — the library rows stay off while it runs.
        public var recentreDuration: TimeInterval = 1.0
        /// How long the robot takes to walk to a move's first frame before it plays.
        public var leadInDuration: TimeInterval = MoveLeadIn.duration
        /// Backend startup budget — upstream's `STARTUP.TIMEOUT_NORMAL`.
        public var daemonStartTimeout: Duration = .seconds(90)
        /// Shutdown budget. Shorter than the start, and not by guesswork: the
        /// daemon's teardown is the sleep animation plus a backend thread it joins
        /// with a 5 s cap, where a start builds a media pipeline and loads a model.
        public var daemonStopTimeout: Duration = .seconds(60)
        /// Motors need a moment to hold their pose before the animation starts.
        public var motorSettleDelay: Duration = .milliseconds(300)
        /// How long the app holding the robot may take to let go before it is
        /// parked anyway.
        ///
        /// The daemon gives the app 20 s to honour SIGINT and then kills it
        /// (`apps/manager.py:301`) and returns the robot to zero after that, so a
        /// normal stop is over in seconds and a stubborn one in twenty-odd. 30 s
        /// clears both. Anything past it is the daemon's one-way `stopping` wedge,
        /// which no client can open — and holding the head up for it would be the
        /// worse answer.
        public var appStopTimeout: Duration = .seconds(30)
        /// Upstream's job-polling cadence, for the same reason it uses it: somebody
        /// is watching their robot and waiting for it to move.
        public var appStopPollInterval: Duration = .milliseconds(500)
        /// How long the daemon's own sleep after an app may take before a robot
        /// still awake is read as one it decided to leave awake.
        ///
        /// Read off 1.11.0's `reset_to_sleep()` rather than guessed: 1.5 s of
        /// debounce, at most 1.5 s lifting the head to zero, 0.2 s, the 2 s sleep
        /// trajectory and the 2 s `goto_sleep()` waits before cutting the motors —
        /// 7.2 s from the slot freeing, which this session notices some way into.
        /// The rest is headroom for the reads around it.
        public var idleResetTimeout: Duration = .seconds(12)
        /// Connect-time readiness budget. We never start a backend during connect,
        /// so a stopped one is reported at once — this only covers the window
        /// between `state == running` and `backend.ready`.
        public var readinessTimeout: Duration = .seconds(8)
        public var readinessPollInterval: Duration = .milliseconds(500)
        /// How long the robot waits, after the last teleop surface lets go, for another
        /// one to take over before it is parked (`RobotSession.endTeleop`).
        ///
        /// A hand-over, not a timeout: pushing the Controller screen over the camera's
        /// pad, or popping it, ends one visit and starts the next, and SwiftUI does not
        /// promise which of the two it reports first. One second is longer than a
        /// navigation transition and short enough that the park still reads as the
        /// answer to leaving.
        public var teleopHandOverGrace: Duration = .seconds(1)

        public init() {}
    }
}
