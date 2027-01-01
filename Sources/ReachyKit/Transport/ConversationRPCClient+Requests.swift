import Foundation
import ReachyJSON

/// The calls this client makes to the conversation app, over the multiplexed
/// socket in ``ConversationRPCClient``. The app answers more methods than these.
///
/// Each is one line because the whole of the work — correlation, the deadline, the
/// failure vocabulary — belongs to the socket rather than to the verb.
public extension ConversationRPCClient {
    /// Kept as a name so the two shipped call sites and their tests still read
    /// `ConversationRPCClient.Failure.methodNotFound`. There is one failure type in
    /// this app and both transports throw it; this is the older spelling of it.
    typealias Failure = ConversationFailure

    func status() async throws -> ConversationBackendStatus {
        try await call("conversation.status", expecting: ConversationBackendStatus.self)
    }

    /// Reads the flag. **The parameters have to be empty**: the app writes the
    /// microphone whenever `muted` is present, so sending `{"muted": false}` to find
    /// out the state would unmute the robot on the way past.
    func microphoneMuted() async throws -> Bool {
        try await call("conversation.mic", expecting: ConversationMicrophoneReply.self).muted
    }

    /// Mutes or unmutes the **robot's** microphone — nothing on this device is
    /// recording, so this switches somebody else's input off.
    @discardableResult
    func setMicrophoneMuted(_ muted: Bool) async throws -> Bool {
        try await call(
            "conversation.mic",
            params: ["muted": .bool(muted)],
            expecting: ConversationMicrophoneReply.self
        ).muted
    }

    /// Stops the robot mid-sentence. The reason the dock has a button at all: a
    /// robot talking over you is answered faster from a phone than by shouting.
    func interrupt() async throws {
        try await call("conversation.interrupt")
    }

    /// Gives the robot something to respond to — not something to read out. See
    /// ``ConversationChannel/say(_:)`` for why that distinction has to survive into
    /// every name above this one.
    func say(_ text: String) async throws {
        try await call("conversation.say", params: ["text": .string(text)])
    }

    func history() async throws -> [ConversationLine] {
        try await call("conversation.history", expecting: ConversationHistoryReply.self).lines
    }

    func languages() async throws -> ConversationLanguages {
        try await call("language.get", expecting: ConversationLanguages.self)
    }

    @discardableResult
    func setLanguage(_ code: String, scope: ConversationLanguages.Scope) async throws -> ConversationLanguages {
        try await call(
            "language.set",
            params: ["language": .string(code), "scope": .string(scope.rawValue)],
            expecting: ConversationLanguages.self
        )
    }

    func memory() async throws -> ConversationMemory {
        try await call("memory.list", expecting: ConversationMemory.self)
    }

    func forgetMemory(id: String) async throws {
        try await call("memory.forget", params: ["id": .string(id)])
    }

    func clearMemory() async throws {
        try await call("memory.clear")
    }

    @discardableResult
    func setMemoryEnabled(_ enabled: Bool) async throws -> Bool {
        try await call(
            "memory.set_enabled",
            params: ["enabled": .bool(enabled)],
            expecting: ConversationSwitchReply.self
        ).enabled
    }

    func vision() async throws -> ConversationVision {
        try await call("vision.get", expecting: ConversationVision.self)
    }

    @discardableResult
    func setVisionEnabled(_ enabled: Bool) async throws -> ConversationVision {
        try await call("vision.set", params: ["enabled": .bool(enabled)], expecting: ConversationVision.self)
    }

    @discardableResult
    func setGesturesEnabled(_ enabled: Bool) async throws -> Bool {
        try await call(
            "gestures.set_enabled",
            params: ["enabled": .bool(enabled)],
            expecting: ConversationSwitchReply.self
        ).enabled
    }

    @discardableResult
    func setGesturesLevel(_ level: ConversationGestures.Level) async throws -> ConversationGestures.Level {
        try await call(
            "gestures.set_level",
            params: ["level": .string(level.rawValue)],
            expecting: ConversationGesturesLevelReply.self
        ).level
    }

    func accessory() async throws -> ConversationAccessory {
        try await call("rfid.status", expecting: ConversationAccessoryReply.self).accessory
    }

    func linkAccessory(to personality: String) async throws {
        try await call(
            "rfid.link_tag",
            params: ["personality": .string(personality)],
            timeout: ConversationAccessory.linkTimeout
        )
    }

    func eraseAccessory() async throws {
        try await call("rfid.erase", params: ["full": .bool(false)], timeout: ConversationAccessory.eraseTimeout)
    }

    func toolAccess(for profile: String?) async throws -> ConversationToolAccess {
        try await call(
            "profile_tools.get",
            params: profile.map { ["profile": .string($0)] } ?? [:],
            expecting: ConversationToolAccess.self
        )
    }

    @discardableResult
    func saveTools(_ enabled: [String], for profile: String) async throws -> ConversationToolAccess {
        try await call(
            "profile_tools.save",
            params: ["profile": .string(profile), "enabled_tools": .array(enabled.map(RemoteValue.string))],
            timeout: ConversationToolAccess.changeTimeout,
            expecting: ConversationToolAccess.self
        )
    }

    @discardableResult
    func resetTools(for profile: String) async throws -> ConversationToolAccess {
        try await call(
            "profile_tools.reset",
            params: ["profile": .string(profile)],
            timeout: ConversationToolAccess.changeTimeout,
            expecting: ConversationToolAccess.self
        )
    }

    func toolSources() async throws -> ConversationToolSources {
        try await call("tool_spaces.list", expecting: ConversationToolSources.self)
    }

    @discardableResult
    func addToolSource(_ request: ConversationToolSourceRequest) async throws -> ConversationToolSources {
        try await call(
            "tool_spaces.add",
            params: request.parameters,
            timeout: ConversationToolSources.changeTimeout,
            expecting: ConversationToolSources.self
        )
    }

    @discardableResult
    func removeToolSource(named name: String) async throws -> ConversationToolSources {
        try await call(
            "tool_spaces.remove",
            params: ["slug": .string(name)],
            timeout: ConversationToolSources.changeTimeout,
            expecting: ConversationToolSources.self
        )
    }

    func personalities() async throws -> ConversationPersonalities {
        try await call("personalities.list", expecting: ConversationPersonalities.self)
    }

    func personas() async throws -> ConversationPersonaCatalogue {
        try await call("personalities.all", expecting: ConversationPersonaCatalogue.self)
    }

    @discardableResult
    func savePersona(_ draft: ConversationPersonaDraft, overwrite: Bool) async throws -> String {
        try await call(
            "personalities.save",
            params: draft.saveParameters(overwrite: overwrite),
            expecting: ConversationPersonaSaveReply.self
        ).value
    }

    func deletePersona(named name: String) async throws {
        try await call("personalities.delete", params: ["name": .string(name)])
    }

    @discardableResult
    func applyPersonality(named name: String, persist: Bool, force: Bool) async throws -> ConversationApplyResult {
        try await call(
            "personalities.apply",
            params: ["name": .string(name), "persist": .bool(persist), "force": .bool(force)],
            expecting: ConversationApplyResult.self
        )
    }

    func voices() async throws -> [String] {
        try await call("voices.list", expecting: [String].self)
    }

    func currentVoice() async throws -> String? {
        try await call("voices.current", expecting: ConversationVoiceReply.self).voice
    }

    @discardableResult
    func applyVoice(_ voice: String) async throws -> ConversationApplyResult {
        try await call("voices.apply", params: ["voice": .string(voice)], expecting: ConversationApplyResult.self)
    }

    @discardableResult
    func saveVoice(_ voice: String) async throws -> ConversationApplyResult {
        try await call("voices.save", params: ["voice": .string(voice)], expecting: ConversationApplyResult.self)
    }
}

extension ConversationRPCClient {
    func call<Reply: Decodable & Sendable>(
        _ method: String,
        params: [String: RemoteValue] = [:],
        timeout: Duration? = nil,
        expecting _: Reply.Type
    ) async throws -> Reply {
        let data = try await call(method, params: params, timeout: timeout)
        do {
            return try JSONCodec.daemon.decode(RPCResult<Reply>.self, from: data).result
        } catch {
            // The app answered something this build cannot read. `.unreachable` is the
            // honest report: the call did not do what was asked, and no reason came
            // back that a screen could put in front of somebody.
            throw ConversationFailure.unreachable
        }
    }
}
