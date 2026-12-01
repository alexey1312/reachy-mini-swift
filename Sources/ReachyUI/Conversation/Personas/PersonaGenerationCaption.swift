import ReachyDesign
import ReachyKit

/// The words for what went wrong in Pollen's Space.
///
/// The Space answers in English and, for a refused job, with its provider's words,
/// so every known failure gets a sentence here. Anything else is a network failure
/// and keeps the system's words.
enum PersonaGenerationCaption {
    /// Nil for a cancelled call, which leaves what is on screen alone.
    static func message(for error: any Error) -> String? {
        if let failure = error as? StickerSpaceClient.Failure {
            return sentence(for: failure)
        }
        return RobotSession.message(for: error)
    }

    static func sentence(for failure: StickerSpaceClient.Failure) -> String {
        switch failure {
        case .busy:
            String(localized: .reachy("Pollen's Space is busy. Try again in a minute."))
        case .timedOut:
            String(localized: .reachy("Pollen's Space did not finish in five minutes. Try again."))
        case .unreadableAnswer:
            String(localized: .reachy("The answer from Pollen's Space was not a personality. Try again."))
        case .jobFailed:
            String(localized: .reachy("Pollen's Space could not draw this avatar. Try another idea."))
        case .noAvatar:
            String(localized: .reachy("Pollen's Space sent no avatar that this app can show."))
        case .http:
            String(localized: .reachy("Pollen's Space did not answer as expected. Try again later."))
        }
    }
}
