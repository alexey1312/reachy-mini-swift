import Foundation

/// One teleop surface on screen, from the moment it opens its channel to the moment it
/// lets go. Handed out by `RobotSession.beginTeleop()` and handed back to `endTeleop`.
public struct TeleopVisit: Hashable, Sendable {
    let id = UUID()
}

/// The surfaces driving the robot now, and whether any of them moved the head.
///
/// **A count, because two surfaces overlap.** An iPad under a sidebar shows the
/// Controller screen beside the pad over the picture, and pushing the Controller over
/// the Live tab starts its visit around the moment the pad's ends. Parking on each exit
/// would put the head back under the surface the reader is moving to. So the robot is
/// parked once the last surface has let go, and `drove` carries over to it: a head a
/// pad moved is still off neutral when the Controller screen that followed it closes.
struct TeleopVisits {
    var open: Set<TeleopVisit> = []
    /// The visit whose end may park the robot: the one that closed last, while no
    /// visit opened after it. Without it, an earlier visit's grace ran out over a later
    /// one's and parked the robot a moment after that later visit closed.
    var pending: TeleopVisit?
    var drove = false
}

/// What the end of the last teleop visit did with the robot.
public enum TeleopParking: Equatable, Sendable {
    /// The zero-pose `goto` went out, followed as a move like a dance's parking.
    case parked
    case skipped(Skip)

    public enum Skip: Equatable, Sendable {
        /// Nothing moved the head this visit, so there is nothing to put back.
        case notDriven
        /// A wake, a sleep or a backend change owns the robot, and parks it itself.
        case powerTransition
        /// An app holds the robot. The app owns the head, and the daemon's idle reset
        /// parks it when the app lets go (`ReachyKit/AGENTS.md`).
        case appRunning
        /// The motors are off, so a `goto` travels nowhere.
        case asleep
        /// A move holds the daemon's one slot; its own end parks the robot.
        case moveRunning
        /// This transport plays no moves, so it has no `goto` either.
        case unavailable
    }
}

public extension RobotSession {
    /// Whether a teleop surface is open, so a hand and not the app decides what the robot does.
    var isTeleoperated: Bool {
        !teleopVisits.open.isEmpty
    }

    /// A teleop surface starts driving. Hand the visit back to ``endTeleop(_:drove:)``.
    func beginTeleop() -> TeleopVisit {
        let visit = TeleopVisit()
        teleopVisits.pending = nil
        teleopVisits.open.insert(visit)
        return visit
    }

    /// A teleop surface lets go, and once no other one drives, the robot goes back to
    /// its zero pose — Pollen's app parks the head when its controller closes, and a
    /// head left turned reads as a robot still being driven.
    ///
    /// Answers nil while another surface still drives, or took over within
    /// `Configuration.teleopHandOverGrace`; that surface's own end decides then. Not
    /// called from a preview, which opens no visit.
    @discardableResult
    func endTeleop(_ visit: TeleopVisit, drove: Bool) async -> TeleopParking? {
        guard teleopVisits.open.remove(visit) != nil else { return nil }
        teleopVisits.drove = teleopVisits.drove || drove
        guard teleopVisits.open.isEmpty else { return nil }
        teleopVisits.pending = visit
        if configuration.teleopHandOverGrace > .zero {
            try? await Task.sleep(for: configuration.teleopHandOverGrace)
        }
        // Also false when a visit opened during the grace, or the connection changed.
        guard teleopVisits.pending == visit else { return nil }
        teleopVisits.pending = nil
        let drove = teleopVisits.drove
        teleopVisits.drove = false
        if let skip = teleopParkingSkip(drove: drove) {
            return .skipped(skip)
        }
        await returnToNeutral()
        return .parked
    }

    /// Walks the robot back to its zero pose and follows that walk to its end — the
    /// parking a recorded move gets when it stops, through the same `recentre`.
    ///
    /// Sends nothing while a move holds the slot, because the parking would claim the
    /// phase over it. Answers the failures, empty when the `goto` went out or the slot
    /// refused it.
    @discardableResult
    func returnToNeutral() async -> [String] {
        guard moveActivity == nil, let client = movesClient else { return [] }
        return await recentre(client: client)
    }
}

extension RobotSession {
    /// Why the end of a teleop visit leaves the robot where it is, or nil to park it.
    ///
    /// In this order because each later reason is moot under an earlier one: an app's
    /// robot is the app's whether or not it is awake.
    func teleopParkingSkip(drove: Bool) -> TeleopParking.Skip? {
        guard drove else { return .notDriven }
        guard powerTransition == nil else { return .powerTransition }
        guard runningApp?.isBusy != true else { return .appRunning }
        guard isAwake else { return .asleep }
        guard moveActivity == nil else { return .moveRunning }
        guard movesClient != nil else { return .unavailable }
        return nil
    }
}
