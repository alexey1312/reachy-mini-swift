import Foundation

/// A robot app's `/rpc` surface over the data channel.
///
/// Daemon 1.10.0 routes JSON-RPC by namespace: it answers `apps.*` itself and relays
/// **everything else** to the running app's own `/rpc`, holding one connection to it
/// and re-broadcasting that app's notifications to every client. So this arm sends no
/// subscribe command of any kind — unlike ``RemoteDaemonLog``, whose `subscribe_logs`
/// is what starts the journal. Adding one here would be a frame the daemon answers
/// with silence.
///
/// No port is involved either: the daemon derives `ws://127.0.0.1:<port>/rpc` from the
/// same `custom_app_url` the LAN arm reads, from the other side of the wire.
struct RemoteConversation: ConversationChannel {
    /// The six the client consumes. `conversation.activity` is deliberately absent —
    /// see ``ConversationEvent/decoded(from:)``.
    static let notificationMethods = [
        "conversation.turn",
        "conversation.transcript",
        "conversation.level",
        "conversation.phase",
        "conversation.personality",
        "rfid.tag",
    ]

    let control: RemoteControlChannel

    func events() -> AsyncStream<ConversationEvent> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: ConversationEvent.self,
            bufferingPolicy: .bufferingNewest(64)
        )
        let pump = Task {
            let sources = await withTaskGroup(of: (Int, AsyncStream<Data>).self) { group in
                for (index, method) in Self.notificationMethods.enumerated() {
                    group.addTask { await (index, control.broadcasts(ofType: method)) }
                }
                var streams = [AsyncStream<Data>?](repeating: nil, count: Self.notificationMethods.count)
                for await (index, source) in group {
                    streams[index] = source
                }
                return streams.compactMap(\.self)
            }
            // The channel was open before this existed, so there is nothing to wait
            // for — but a consumer still needs the seam marked, and marking it in one
            // place on both arms is what lets a transcript treat them alike.
            continuation.yield(.opened)

            await withTaskGroup(of: Void.self) { group in
                for source in sources {
                    group.addTask {
                        for await data in source {
                            guard let event = ConversationEvent.decoded(from: data) else { continue }
                            continuation.yield(event)
                        }
                    }
                }
                // Every source is drained, unlike `RemoteDaemonLog`, which ends on the
                // first one because its two are a feed and that feed's own failure.
                // These are one conversation: ending on whichever runs dry first
                // would take the transcript down at the first quiet moment.
                await group.waitForAll()
            }
            continuation.yield(.closed)
            continuation.finish()
        }
        continuation.onTermination = { _ in pump.cancel() }
        return stream
    }

    // MARK: Requests

    func status() async throws -> ConversationBackendStatus {
        try await call("conversation.status", expecting: ConversationBackendStatus.self)
    }

    func microphoneMuted() async throws -> Bool {
        // An empty object, and it has to be: `{"muted": false}` would *unmute* the
        // robot on what a caller asked for as a read.
        try await call("conversation.mic", expecting: ConversationMicrophoneReply.self).muted
    }

    @discardableResult
    func setMicrophoneMuted(_ muted: Bool) async throws -> Bool {
        try await call(
            "conversation.mic",
            params: ["muted": .bool(muted)],
            expecting: ConversationMicrophoneReply.self
        ).muted
    }

    func interrupt() async throws {
        try await call("conversation.interrupt")
    }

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
        try await call(
            "voices.apply",
            params: ["voice": .string(voice)],
            expecting: ConversationApplyResult.self
        )
    }

    @discardableResult
    func saveVoice(_ voice: String) async throws -> ConversationApplyResult {
        try await call(
            "voices.save",
            params: ["voice": .string(voice)],
            expecting: ConversationApplyResult.self
        )
    }

    /// The relay's data channel outlives every conversation on it, so there is
    /// nothing here to release — the distinction ``TeleopChannel`` draws.
    func close() async {}

    // MARK: -

    /// Both wrappers exist to turn the channel's vocabulary into the conversation's in
    /// one place. Without them every verb above would have to catch
    /// ``RemoteControlChannel/Failure`` itself, and a missed one would reach a screen
    /// as a sentence where it expected a code to branch on.
    private func call(
        _ method: String,
        params: [String: RemoteValue] = [:],
        timeout: Duration? = nil
    ) async throws {
        do {
            try await control.call(method, params: params, timeout: timeout)
        } catch let failure as RemoteControlChannel.Failure {
            throw ConversationFailure(relay: failure)
        }
    }

    private func call<Reply: Decodable & Sendable>(
        _ method: String,
        params: [String: RemoteValue] = [:],
        timeout: Duration? = nil,
        expecting: Reply.Type
    ) async throws -> Reply {
        do {
            return try await control.call(method, params: params, timeout: timeout, expecting: expecting)
        } catch let failure as RemoteControlChannel.Failure {
            throw ConversationFailure(relay: failure)
        } catch is DecodingError {
            // The app answered something this build cannot read. `.unreachable` is
            // the honest report: the call did not do what was asked and no reason
            // came back that a screen could show.
            throw ConversationFailure.unreachable
        }
    }
}
