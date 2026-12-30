/// What the daemon's move slot holds, for the screens that draw it.
public extension RobotSession {
    var currentMove: MovePlayback? {
        moveActivity?.playback
    }

    var isStoppingMove: Bool {
        if case .stopping = moveActivity {
            true
        } else {
            false
        }
    }

    /// The robot is walking back to its zero pose. Nothing to stop, and the
    /// library is briefly unavailable — the daemon would run a play issued now
    /// beside the parking, and the two would fight over the head.
    var isRecentring: Bool {
        if case .recentring = moveActivity {
            true
        } else {
            false
        }
    }
}
