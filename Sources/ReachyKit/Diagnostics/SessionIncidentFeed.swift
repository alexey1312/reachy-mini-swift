import Foundation

/// Turns a change of `RobotSession.phase` into an incident, or into nothing.
///
/// Only the two edges of a drop count. A first connect is not a recovery, a
/// disconnect is somebody's choice, and a failed connect attempt already has the
/// gate to say so — so `.connecting → .connected`, `→ .idle` and every step inside
/// `.connecting` answer `nil`.
public enum SessionIncidentFeed {
    public static func report(
        from old: RobotSession.ConnectionPhase,
        to new: RobotSession.ConnectionPhase
    ) -> ConnectionIncident.Report? {
        switch (old, new) {
        case (.connected, .unreachable): ConnectionIncident.Report(.linkDegraded)
        case (.unreachable, .connected): ConnectionIncident.Report(.linkRecovered)
        default: nil
        }
    }

    /// A note for a session that connects, with the kind of link and the daemon version.
    ///
    /// The journal outlives a session, and the export's header names only the session
    /// at the time of the export. So without this line, an incident of an earlier robot
    /// reads as one of the robot in the header. Every incident after the note belongs to
    /// the session that the note names, until the next note.
    ///
    /// Nil for a return from `.unreachable`, which `report(from:to:)` records as a
    /// recovery, and for a change while connected. `link` is a log token, such as `lan`
    /// or `relay`, and never an address.
    public static func connectNote(
        from old: RobotSession.ConnectionPhase,
        to new: RobotSession.ConnectionPhase,
        link: String
    ) -> ConnectionIncident.Report? {
        guard case let .connected(robot) = new else { return nil }
        switch old {
        case .connected, .unreachable: return nil
        // A robot taken back is a session of its own, over a new link.
        case .idle, .connecting, .lent: break
        }
        let version = robot.daemonVersion ?? "unknown"
        return ConnectionIncident.Report(.note, detail: "Connected over \(link), daemon \(version).")
    }
}
