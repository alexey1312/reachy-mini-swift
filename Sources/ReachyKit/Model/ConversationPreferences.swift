import Foundation

/// What the conversation app answers about its language (`language.get` and
/// `language.set`, app 1.2.0).
///
/// The app transcribes in one language or detects it (`auto`). A change restarts the
/// voice backend, so the conversation reconnects.
public struct ConversationLanguages: Sendable, Equatable, Decodable {
    /// One language the app's speech service accepts.
    public struct Choice: Sendable, Equatable, Decodable, Identifiable {
        /// A two-letter code, the value `language.set` takes.
        public let code: String
        /// The English name.
        public let name: String
        /// The name in the language itself, which is what a reader looks for.
        public let nativeName: String
        public let flag: String

        public var id: String {
            code
        }

        public init(code: String, name: String, nativeName: String, flag: String = "") {
            self.code = code
            self.name = name
            self.nativeName = nativeName
            self.flag = flag
        }

        private enum CodingKeys: String, CodingKey {
            case code
            case name
            case nativeName = "native_name"
            case flag
        }
    }

    /// Which personalities `language.set` saves a language for (its `scope`).
    public enum Scope: String, Sendable {
        /// The personality in use alone (`profile`).
        case personality = "profile"
        /// Every personality (`all`). The app also drops the language that each
        /// personality had of its own.
        case everyPersonality = "all"
    }

    /// The code the app now uses, or `auto`.
    public let current: String
    /// What the app uses when nothing is set, or `auto`.
    public let defaultLanguage: String?
    /// The language saved for the personality in use alone (`profile_language`), or nil
    /// when that personality uses the language saved for every personality.
    public let personalityLanguage: String?
    public let choices: [Choice]

    /// The value that makes the app detect the language itself.
    public static let automatic = "auto"

    public init(
        current: String,
        defaultLanguage: String? = nil,
        personalityLanguage: String? = nil,
        choices: [Choice]
    ) {
        self.current = current
        self.defaultLanguage = defaultLanguage
        self.personalityLanguage = personalityLanguage
        self.choices = choices
    }

    /// The scope that the app's own page picks for a change. A personality with a
    /// language of its own keeps the change to itself, and the languages of the other
    /// personalities stay.
    public var scopeOfChange: Scope {
        personalityLanguage == nil ? .everyPersonality : .personality
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            current: container.decodeIfPresent(String.self, forKey: .language) ?? Self.automatic,
            defaultLanguage: container.decodeIfPresent(String.self, forKey: .defaultLanguage),
            personalityLanguage: container.decodeIfPresent(String.self, forKey: .personalityLanguage),
            choices: container.decodeIfPresent([Choice].self, forKey: .choices) ?? []
        )
    }

    private enum CodingKeys: String, CodingKey {
        case language
        case defaultLanguage = "default_language"
        case personalityLanguage = "profile_language"
        case choices
    }
}

/// What the conversation app remembers about the people it talks to (`memory.list`,
/// app 1.2.0).
///
/// The app writes the facts itself, from what it hears, into its own directory on the
/// robot. This device only shows them and asks the app to forget them. Nothing here
/// keeps a copy.
public struct ConversationMemory: Sendable, Equatable, Decodable {
    public struct Fact: Sendable, Equatable, Decodable, Identifiable {
        public let id: String
        public let text: String
        /// When the app wrote it. The wire carries milliseconds since 1970.
        public let createdAt: Date?

        public init(id: String, text: String, createdAt: Date? = nil) {
            self.id = id
            self.text = text
            self.createdAt = createdAt
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let milliseconds = try? container.decodeIfPresent(Double.self, forKey: .createdAt)
            try self.init(
                id: container.decode(String.self, forKey: .id),
                text: container.decode(String.self, forKey: .text),
                createdAt: milliseconds.map { Date(timeIntervalSince1970: $0 / 1000) }
            )
        }

        private enum CodingKeys: String, CodingKey {
            case id
            case text
            case createdAt
        }
    }

    /// Oldest first, as the app stores them.
    public let facts: [Fact]
    /// How many the app keeps. It drops the oldest past this.
    public let capacity: Int?
    /// Whether the app writes new facts and reads them into the conversation.
    public let isEnabled: Bool

    public init(facts: [Fact], capacity: Int? = nil, isEnabled: Bool) {
        self.facts = facts
        self.capacity = capacity
        self.isEnabled = isEnabled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            facts: container.decodeIfPresent([Fact].self, forKey: .facts) ?? [],
            capacity: container.decodeIfPresent(Int.self, forKey: .maxFacts),
            isEnabled: container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        )
    }

    private enum CodingKeys: String, CodingKey {
        case facts
        case maxFacts = "max_facts"
        case enabled
    }
}

/// Whether the conversation app may look through the robot's camera (`vision.get` and
/// `vision.set`, app 1.2.0).
///
/// The camera stays one of the model's tools either way; switched off, it answers that
/// it cannot see. The app registers these methods only when it has the tool's
/// dependencies, so an app without them answers `-32601`.
public struct ConversationVision: Sendable, Equatable, Decodable {
    public let isEnabled: Bool
    /// The app was started with `--no-camera`, and it refuses to switch the camera on.
    public let isForcedOff: Bool

    public init(isEnabled: Bool, isForcedOff: Bool = false) {
        self.isEnabled = isEnabled
        self.isForcedOff = isForcedOff
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            isEnabled: container.decode(Bool.self, forKey: .enabled),
            isForcedOff: container.decodeIfPresent(Bool.self, forKey: .forcedOff) ?? false
        )
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case forcedOff = "forced_off"
    }
}

/// The reply to `memory.set_enabled` and to `gestures.set_enabled`.
struct ConversationSwitchReply: Decodable {
    let enabled: Bool
}
