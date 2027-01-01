import Foundation
import ReachyDesign
import ReachyKit

/// The words for what went wrong with a skill, and whether the robot can have done it anyway.
enum SkillFailureCaption {
    static func failure(for error: any Error) -> TalkSkills.Failure {
        switch error {
        case ConversationFailure.methodNotFound:
            return .unsupported
        case ConversationFailure.timedOut, ConversationFailure.unreachable:
            // Logged by the same funnel as every other failed call.
            _ = RobotSession.message(for: error)
            return .unanswered(unanswered)
        case ConversationToolError.serversUnsupported:
            return .refused(updateForServers)
        case ConversationToolError.noEncryptedLink:
            return .refused(noEncryptedLink)
        default:
            break
        }
        guard let failure = error as? ConversationFailure else {
            return .unanswered(RobotSession.message(for: error) ?? unanswered)
        }
        let words = RobotSession.message(for: failure) ?? unanswered
        switch failure.reason {
        case .toolSourceNotInstalled: return .notInstalled
        case .appUnavailable: return .unanswered(unanswered)
        // The app's own sentence says what the source answered, for example HTTP 401.
        default: return .refused(failure.reason.flatMap(sentence) ?? words)
        }
    }

    private static func sentence(for reason: ConversationReason) -> String? {
        switch reason {
        case .notRunning:
            String(localized: .reachy("The conversation app is not running. Start it, then try again."))
        case .profileLocked:
            String(localized: .reachy("The conversation app has locked its skills."))
        case .unknownProfile:
            String(localized: .reachy("The robot no longer has this personality."))
        case .toolSourceNameTaken:
            String(localized: .reachy("Another source has this name. Choose a different one."))
        case .invalidToolSelection:
            String(localized: .reachy("The robot no longer offers one of these skills."))
        default:
            nil
        }
    }

    static var unanswered: String {
        String(localized: .reachy("The conversation app did not answer. Make sure that it runs, then try again."))
    }

    static var updateForServers: String {
        String(
            localized: .reachy("Update the conversation app on the robot to 1.3.1 or later to add your own servers.")
        )
    }

    static var noEncryptedLink: String {
        String(localized: .reachy("No encrypted connection to the robot opened, so nothing was sent."))
    }
}
