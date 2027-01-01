import Foundation

/// One tool that a personality can use in a conversation (`available_tools`).
public struct ConversationTool: Hashable, Sendable, Identifiable, Decodable {
    public enum Kind: Hashable, Sendable {
        /// Comes with the conversation app.
        case builtIn
        /// A Python file in the app's tools folder on the robot.
        case external
        /// A Hugging Face Space or an MCP server.
        case source
        case unknown(String)

        init(_ wire: String) {
            self = switch wire {
            case "shared": .builtIn
            case "external": .external
            case "tool_space": .source
            default: .unknown(wire)
            }
        }
    }

    public let id: String
    public let kind: Kind
    /// For ``Kind/source``: `owner/name` for a Space, and the alias for an MCP server.
    public let source: String
    /// What the source says about the tool. The app's own tools send nothing.
    public let summary: String

    public init(id: String, kind: Kind = .builtIn, source: String = "Built-in", summary: String = "") {
        self.id = id
        self.kind = kind
        self.source = source
        self.summary = summary
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(String.self, forKey: .id),
            kind: Kind(container.decodeIfPresent(String.self, forKey: .kind) ?? ""),
            source: container.decodeIfPresent(String.self, forKey: .source) ?? "",
            summary: container.decodeIfPresent(String.self, forKey: .description) ?? ""
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, source, description
    }
}

/// The tools of one personality (`profile_tools.get`, `.save` and `.reset`, app 1.0 and later).
public struct ConversationToolAccess: Hashable, Sendable, Decodable {
    public struct Profile: Hashable, Sendable, Identifiable, Decodable {
        public let id: String
        public let isActive: Bool

        public init(id: String, isActive: Bool = false) {
            self.id = id
            self.isActive = isActive
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(
                id: container.decode(String.self, forKey: .id),
                isActive: container.decodeIfPresent(Bool.self, forKey: .active) ?? false
            )
        }

        private enum CodingKeys: String, CodingKey {
            case id, active
        }
    }

    /// A change loads the app's tools again before the app answers.
    static let changeTimeout: Duration = .seconds(30)

    public let profile: String
    /// Reachy uses this personality now, so a change restarts the conversation.
    public let isActive: Bool
    /// The owner changed the tools that the personality came with.
    public let isCustomized: Bool
    public let isEditable: Bool
    public let profiles: [Profile]
    /// In the app's own order, with the tools whose source is gone.
    public let enabled: [String]
    public let available: [ConversationTool]
    /// Tools that are on and that nothing offers now.
    public let unavailable: [String]

    public init(
        profile: String,
        isActive: Bool = true,
        isCustomized: Bool = false,
        isEditable: Bool = true,
        profiles: [Profile] = [],
        enabled: [String] = [],
        available: [ConversationTool] = [],
        unavailable: [String] = []
    ) {
        self.profile = profile
        self.isActive = isActive
        self.isCustomized = isCustomized
        self.isEditable = isEditable
        self.profiles = profiles
        self.enabled = enabled
        self.available = available
        self.unavailable = unavailable
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            profile: container.decode(String.self, forKey: .profile),
            isActive: container.decodeIfPresent(Bool.self, forKey: .isActive) ?? false,
            isCustomized: container.decodeIfPresent(Bool.self, forKey: .overridden) ?? false,
            isEditable: container.decodeIfPresent(Bool.self, forKey: .editable) ?? true,
            profiles: container.decodeIfPresent([Profile].self, forKey: .profiles) ?? [],
            enabled: container.decodeIfPresent([String].self, forKey: .enabledTools) ?? [],
            available: container.decodeIfPresent([ConversationTool].self, forKey: .availableTools) ?? [],
            unavailable: container.decodeIfPresent([String].self, forKey: .unavailableEnabledTools) ?? []
        )
    }

    /// The whole list `profile_tools.save` takes: this one with `changes` made to it.
    ///
    /// A tool this client does not know stays in the list, and the order stays too.
    public func enabled(applying changes: [String: Bool]) -> [String] {
        let kept = enabled.filter { changes[$0] != false }
        return kept + changes.filter(\.value).keys.sorted().filter { !kept.contains($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case profile, overridden, editable, profiles
        case isActive = "is_active"
        case enabledTools = "enabled_tools"
        case availableTools = "available_tools"
        case unavailableEnabledTools = "unavailable_enabled_tools"
    }
}

/// Where tools come from besides the app itself (`tool_spaces.*`, app 1.0 and later).
public struct ConversationToolSources: Hashable, Sendable, Decodable {
    public struct Source: Hashable, Sendable, Identifiable, Decodable {
        /// `owner/name` for a Space. For an MCP server it is the alias: the app keeps the
        /// address to itself, because an address can hold a secret.
        public let name: String
        public let isPrivate: Bool
        public let toolCount: Int

        public var id: String { name }

        /// An MCP server added by its address, which the app lists from 1.3.1.
        public var isServer: Bool { !name.contains("/") }

        public init(name: String, isPrivate: Bool = false, toolCount: Int = 1) {
            self.name = name
            self.isPrivate = isPrivate
            self.toolCount = toolCount
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(
                name: container.decode(String.self, forKey: .slug),
                isPrivate: container.decodeIfPresent(Bool.self, forKey: .private) ?? false,
                toolCount: container.decodeIfPresent(Int.self, forKey: .toolCount) ?? 0
            )
        }

        private enum CodingKeys: String, CodingKey {
            case slug
            case `private`
            case toolCount = "tool_count"
        }
    }

    /// What the app's own page waits: an install asks the source for its tools first.
    static let changeTimeout: Duration = .seconds(60)

    public let sources: [Source]
    public let isEditable: Bool

    public init(sources: [Source], isEditable: Bool = true) {
        self.sources = sources
        self.isEditable = isEditable
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sources: container.decodeIfPresent([Source].self, forKey: .spaces) ?? [],
            isEditable: container.decodeIfPresent(Bool.self, forKey: .editable) ?? true
        )
    }

    public func contains(_ name: String) -> Bool {
        sources.contains { $0.name == name }
    }

    private enum CodingKeys: String, CodingKey {
        case spaces, editable
    }
}
