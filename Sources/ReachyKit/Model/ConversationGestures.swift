import Foundation

/// Whether Reachy moves to match what it says and hears, and how readily (app 1.3.0).
///
/// The app plays a short cut of a recorded emotion at the start of a sentence, chosen by
/// a small model on the robot. The level is how sure that model must be.
///
/// No method reads these. `conversation.status` carries them.
public struct ConversationGestures: Sendable, Equatable {
    /// A level this build does not know is carried as itself, so that a picker can show
    /// it rather than a wrong one (project rule 3).
    public enum Level: Sendable, Hashable {
        case whenNecessary
        case whenSure
        case whenUnsure
        case everySentence
        case unknown(String)

        /// Calmest first, the app's own order.
        public static let known: [Level] = [.whenNecessary, .whenSure, .whenUnsure, .everySentence]

        public init(rawValue: String) {
            self = Self.known.first { $0.rawValue == rawValue } ?? .unknown(rawValue)
        }

        public var rawValue: String {
            switch self {
            case .whenNecessary: "when_necessary"
            case .whenSure: "when_sure"
            case .whenUnsure: "when_unsure"
            case .everySentence: "every_sentence"
            case let .unknown(value): value
            }
        }
    }

    public var isEnabled: Bool
    public var level: Level?

    public init(isEnabled: Bool, level: Level? = nil) {
        self.isEnabled = isEnabled
        self.level = level
    }
}

/// The reply to `gestures.set_level`.
struct ConversationGesturesLevelReply: Decodable {
    let level: ConversationGestures.Level

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        level = try ConversationGestures.Level(rawValue: container.decode(String.self, forKey: .level))
    }

    private enum CodingKeys: String, CodingKey {
        case level
    }
}
