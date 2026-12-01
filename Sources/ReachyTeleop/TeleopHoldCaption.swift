import Foundation
import ReachyDesign
import ReachyKit

/// The one short line a teleop surface shows while it stands down, and why.
///
/// Here rather than in ReachyUI because the TV app stands down for the same reasons
/// and links this module, not that one. The words are the ones the Moves strip and the
/// power rows already use, so the catalogue gains nothing.
public extension RobotSession.TeleopHold {
    var caption: LocalizedStringResource {
        switch self {
        case let .powerTransition(transition): transition.caption
        case .move: .reachy("A move is running on the robot")
        case .recentring: .reachy("Returning to neutral…")
        }
    }
}

public extension RobotSession.PowerTransition {
    /// What the robot is visibly doing. Starting a cold backend can take up to 90 s, so
    /// that one says so: silence would read as a hang. ReachyUI's `statusText` reads it.
    var caption: LocalizedStringResource {
        switch self {
        case .startingBackend: .reachy("Starting the motors and camera… this can take a minute")
        // Says the sleep out loud because it is the part the reader can see: the robot
        // parks its head first and the backend goes only after that.
        case .stoppingBackend: .reachy("Powering off… going to sleep first")
        case .wakingUp: .reachy("Waking up…")
        case .goingToSleep: .reachy("Going to sleep…")
        }
    }
}
