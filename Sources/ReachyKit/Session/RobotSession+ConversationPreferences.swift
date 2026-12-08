import Foundation

/// The conversation app's language, memory and vision (app 1.2.0), each through one
/// channel opened for the call, as the voice and personality calls are.
public extension RobotSession {
    func conversationLanguages(for app: RobotApp) async throws -> ConversationLanguages {
        try await withConversation(for: app) { try await $0.languages() }
    }

    @discardableResult
    func setConversationLanguage(
        _ code: String,
        scope: ConversationLanguages.Scope,
        for app: RobotApp
    ) async throws -> ConversationLanguages {
        try await withConversation(for: app) { try await $0.setLanguage(code, scope: scope) }
    }

    func conversationMemory(for app: RobotApp) async throws -> ConversationMemory {
        try await withConversation(for: app) { try await $0.memory() }
    }

    func forgetConversationMemory(id: String, for app: RobotApp) async throws {
        try await withConversation(for: app) { try await $0.forgetMemory(id: id) }
    }

    func clearConversationMemory(for app: RobotApp) async throws {
        try await withConversation(for: app) { try await $0.clearMemory() }
    }

    @discardableResult
    func setConversationMemoryEnabled(_ enabled: Bool, for app: RobotApp) async throws -> Bool {
        try await withConversation(for: app) { try await $0.setMemoryEnabled(enabled) }
    }

    func conversationVision(for app: RobotApp) async throws -> ConversationVision {
        try await withConversation(for: app) { try await $0.vision() }
    }

    @discardableResult
    func setConversationVisionEnabled(_ enabled: Bool, for app: RobotApp) async throws -> ConversationVision {
        try await withConversation(for: app) { try await $0.setVisionEnabled(enabled) }
    }

    /// Every personality in full (`personalities.all`).
    func conversationPersonas(for app: RobotApp) async throws -> ConversationPersonaCatalogue {
        try await withConversation(for: app) { try await $0.personas() }
    }

    @discardableResult
    func saveConversationPersona(
        _ draft: ConversationPersonaDraft,
        overwrite: Bool,
        for app: RobotApp
    ) async throws -> String {
        try await withConversation(for: app) { try await $0.savePersona(draft, overwrite: overwrite) }
    }

    func deleteConversationPersona(named name: String, for app: RobotApp) async throws {
        try await withConversation(for: app) { try await $0.deletePersona(named: name) }
    }

    @discardableResult
    func setConversationGesturesEnabled(_ enabled: Bool, for app: RobotApp) async throws -> Bool {
        try await withConversation(for: app) { try await $0.setGesturesEnabled(enabled) }
    }

    @discardableResult
    func setConversationGesturesLevel(
        _ level: ConversationGestures.Level,
        for app: RobotApp
    ) async throws -> ConversationGestures.Level {
        try await withConversation(for: app) { try await $0.setGesturesLevel(level) }
    }
}
