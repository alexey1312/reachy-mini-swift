import ReachyDesign
import ReachyKit

/// The words for the app's refusals of a personality change.
///
/// The app sends a stable reason and, for most of them, a sentence that is only the
/// reason again (`RouteError` uses the reason as its message). So the known reasons
/// get a sentence here, and anything else keeps the robot's own words.
enum PersonaFailureCaption {
    /// Nil for a cancelled call, which leaves what is on screen alone.
    static func message(for error: any Error) -> String? {
        if let failure = error as? ConversationFailure, let reason = failure.reason, let known = sentence(for: reason) {
            return known
        }
        return RobotSession.message(for: error)
    }

    static func sentence(for reason: ConversationReason) -> String? {
        switch reason {
        case .profileLocked:
            String(localized: .reachy("The conversation app has locked its personality, so it cannot be changed."))
        case .profileExists:
            String(localized: .reachy("A personality with this name exists. Choose another name."))
        case .invalidName:
            String(localized: .reachy("Use only letters, digits, hyphens and underscores in the name."))
        case .invalidInstructions:
            String(localized: .reachy("Write the instructions first."))
        case .profileInUse:
            String(localized: .reachy("Reachy uses this personality now or starts with it. Choose another one first."))
        case .notDeletable:
            String(localized: .reachy("This personality comes with the app, so it cannot be deleted."))
        default:
            nil
        }
    }
}
