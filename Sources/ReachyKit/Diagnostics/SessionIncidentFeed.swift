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
}
