import Foundation

/// One personality the conversation app has, with what it says and sounds like
/// (`personalities.all`, app 1.0 and later).
///
/// The robot owns the list. A personality under `user_personalities/` is one that a
/// person wrote, and only that kind can be changed or deleted; the others ship with
/// the app, and a change to one of them is saved as a new personality.
public struct ConversationPersona: Sendable, Equatable, Identifiable, Decodable {
    /// The app's own identifier: `default`, `noir_detective`, `user_personalities/guide`.
    public let name: String
    public let instructions: String
    /// What Reachy says first. Empty when the personality has no greeting.
    public let greeting: String
    /// The voice the profile names, or the app's default voice when it names none.
    public let voice: String?
    /// The profile names no voice of its own, and ``voice`` is the app's default.
    public let usesDefaultVoice: Bool
    public let toolsText: String?

    public var id: String {
        name
    }

    /// The folder the app keeps the personalities a person wrote in.
    public static let userPrefix = "user_personalities/"

    /// A person wrote this one, so it can be changed and deleted.
    public var isUserMade: Bool {
        name.hasPrefix(Self.userPrefix)
    }

    /// The name without the folder: what `personalities.save` takes.
    public var bareName: String {
        isUserMade ? String(name.dropFirst(Self.userPrefix.count)) : name
    }

    public init(
        name: String,
        instructions: String,
        greeting: String = "",
        voice: String? = nil,
        usesDefaultVoice: Bool = false,
        toolsText: String? = nil
    ) {
        self.name = name
        self.instructions = instructions
        self.greeting = greeting
        self.voice = voice
        self.usesDefaultVoice = usesDefaultVoice
        self.toolsText = toolsText
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            name: container.decode(String.self, forKey: .name),
            instructions: container.decodeIfPresent(String.self, forKey: .instructions) ?? "",
            greeting: container.decodeIfPresent(String.self, forKey: .greeting) ?? "",
            voice: container.decodeIfPresent(String.self, forKey: .voice),
            usesDefaultVoice: container.decodeIfPresent(Bool.self, forKey: .usesDefaultVoice) ?? false,
            toolsText: container.decodeIfPresent(String.self, forKey: .toolsText)
        )
    }

    /// Spelled out for the reason ``ConversationPersonalities`` gives: `JSONCodec.daemon`
    /// converts no key, so a missing mapping decodes to nil in silence.
    private enum CodingKeys: String, CodingKey {
        case name
        case instructions
        case greeting
        case voice
        case toolsText = "tools_text"
        case usesDefaultVoice = "uses_default_voice"
    }
}

/// Every personality, and which one is in use (`personalities.all`).
///
/// The same envelope as ``ConversationPersonalities``, with each personality read in
/// full. Each entry includes the tools to use for a copy.
public struct ConversationPersonaCatalogue: Sendable, Equatable, Decodable {
    public let personas: [ConversationPersona]
    public let current: String?
    public let startup: String?
    public let isLocked: Bool
    public let lockedTo: String?

    public init(
        personas: [ConversationPersona],
        current: String? = nil,
        startup: String? = nil,
        isLocked: Bool = false,
        lockedTo: String? = nil
    ) {
        self.personas = personas
        self.current = current
        self.startup = startup
        self.isLocked = isLocked
        self.lockedTo = lockedTo
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            personas: container.decodeIfPresent([ConversationPersona].self, forKey: .personalities) ?? [],
            current: container.decodeIfPresent(String.self, forKey: .current),
            startup: container.decodeIfPresent(String.self, forKey: .startup),
            isLocked: container.decodeIfPresent(Bool.self, forKey: .locked) ?? false,
            lockedTo: container.decodeIfPresent(String.self, forKey: .lockedTo)
        )
    }

    /// The app refuses to delete the personality in use and the one it starts with
    /// (`profile_in_use`), so a screen offers no Delete for either.
    public func isInUse(_ persona: ConversationPersona) -> Bool {
        persona.name == current || persona.name == startup
    }

    private enum CodingKeys: String, CodingKey {
        case personalities
        case current
        case startup
        case locked
        case lockedTo = "locked_to"
    }
}

/// What a person wrote, on its way to `personalities.save`.
public struct ConversationPersonaDraft: Sendable, Equatable {
    /// The name without the `user_personalities/` folder.
    public var name: String
    public var instructions: String
    public var greeting: String
    /// Nil is the app's default voice. It goes out as an empty string. App 1.3.0 reads
    /// that as a personality with no voice of its own, which follows the default, and an
    /// older app writes its default voice into the profile, as it does for no voice at all.
    public var voice: String?
    /// A copy includes the source tools. An empty string selects no tools.
    public var toolsText: String?

    public init(name: String = "", instructions: String = "", greeting: String = "", voice: String? = nil) {
        self.name = name
        self.instructions = instructions
        self.greeting = greeting
        self.voice = voice
    }

    /// The app's own rule (`save_user_personality`): letters, digits, `-` and `_`,
    /// after it trims the ends.
    public static func isValidName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
        }
    }

    /// The app refuses instructions that are only white space (`invalid_instructions`).
    public var hasInstructions: Bool {
        !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

extension ConversationPersonaDraft {
    /// Both transports use these parameters.
    func saveParameters(overwrite: Bool) -> [String: RemoteValue] {
        var parameters: [String: RemoteValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "instructions": .string(instructions),
            "greeting": .string(greeting),
            "overwrite": .bool(overwrite),
            "voice": .string(voice ?? ""),
        ]
        if let toolsText {
            parameters["tools_text"] = .string(toolsText)
        }
        return parameters
    }
}

/// What `personalities.save` answers: the saved personality's identifier.
struct ConversationPersonaSaveReply: Decodable {
    let value: String
}

#if DEBUG
    public extension ConversationPersonaCatalogue {
        /// Two that ship with the app and two that a person wrote, one of them in use.
        static let preview = ConversationPersonaCatalogue(
            personas: [
                ConversationPersona(
                    name: "default",
                    instructions: "You are Reachy Mini, a small and curious robot. Keep your answers short.",
                    greeting: "Hello! What shall we do?",
                    voice: "alloy",
                    usesDefaultVoice: true
                ),
                ConversationPersona(
                    name: "noir_detective",
                    instructions: "You are a detective from an old film. Speak in short, dry sentences.",
                    greeting: "Another rainy night in the city.",
                    voice: "verse"
                ),
                ConversationPersona(
                    name: "user_personalities/garden_guide",
                    instructions: "You know every plant in the garden. Answer questions about watering and light.",
                    greeting: "Which plant shall we look at?",
                    voice: "coral"
                ),
                ConversationPersona(
                    name: "user_personalities/quiz_host",
                    instructions: "You ask one quiz question at a time and keep the score.",
                    voice: "alloy"
                ),
            ],
            current: "user_personalities/garden_guide",
            startup: "default"
        )
    }
#endif
