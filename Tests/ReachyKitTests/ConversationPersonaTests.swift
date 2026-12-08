import Foundation
import ReachyJSON
@testable import ReachyKit
import Testing

/// `personalities.all`, `.save` and `.delete` (conversation app 1.0 and later), read
/// from `personality_routes.py` at the v1.2.0 tag.
@Suite("Conversation personas", .timeLimit(.minutes(1)))
struct ConversationPersonaTests {
    /// The robot sends the tools for each personality.
    private static let catalogue = #"""
    {"personalities":[
      {"name":"default","instructions":"Be kind.","greeting":"","tools_text":"dance\n","voice":"alloy",
       "uses_default_voice":true,"available_tools":["dance"],"enabled_tools":["dance"],"avatar_id":"a1"},
      {"name":"user_personalities/guide","instructions":"Show the way.","greeting":"Hello!","voice":"coral",
       "uses_default_voice":false,"available_tools":[],"enabled_tools":[],"avatar_id":"a2"}
    ],"current":"user_personalities/guide","startup":"default","locked":false,"locked_to":null}
    """#

    private func relay() -> (RemoteConversation, FakeDataChannel) {
        let fake = FakeDataChannel(replies: [:], isOpen: true)
        let control = RemoteControlChannel(channel: fake, timeout: .seconds(5), openingTimeout: .seconds(5))
        return (RemoteConversation(control: control), fake)
    }

    private func sentObject(_ fake: FakeDataChannel) throws -> [String: Any] {
        let frame = try #require(fake.sent.first)
        return try #require(try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
    }

    @Test("the catalogue decodes every personality and the in-use pair")
    func decodesTheCatalogue() throws {
        let catalogue = try JSONCodec.daemon.decode(ConversationPersonaCatalogue.self, from: Data(Self.catalogue.utf8))

        #expect(catalogue.personas.map(\.name) == ["default", "user_personalities/guide"])
        #expect(catalogue.current == "user_personalities/guide")
        #expect(catalogue.startup == "default")
        #expect(catalogue.isLocked == false)
        let guide = catalogue.personas[1]
        #expect(guide.isUserMade)
        #expect(guide.bareName == "guide")
        #expect(guide.greeting == "Hello!")
        #expect(guide.usesDefaultVoice == false)
        #expect(catalogue.personas[0].usesDefaultVoice)
        #expect(catalogue.personas[0].toolsText == "dance\n")
        #expect(guide.toolsText == nil)
        #expect(catalogue.isInUse(guide))
        #expect(catalogue.isInUse(catalogue.personas[0]))
    }

    @Test("a name is the app's: letters, digits, hyphens and underscores")
    func validatesNames() {
        #expect(ConversationPersonaDraft.isValidName("garden_guide-2"))
        #expect(ConversationPersonaDraft.isValidName("  padded  "))
        #expect(!ConversationPersonaDraft.isValidName(""))
        #expect(!ConversationPersonaDraft.isValidName("two words"))
        #expect(!ConversationPersonaDraft.isValidName("../guide"))
        #expect(!ConversationPersonaDraft.isValidName("café"))
    }

    @Test(
        "a save includes tool settings only when the draft supplies them",
        arguments: [nil, "", "dance\n"] as [String?]
    )
    func savesWithToolSettings(_ tools: String?) async throws {
        let (conversation, fake) = relay()
        var draft = ConversationPersonaDraft(name: " guide ", instructions: "Show the way.", greeting: "Hi")
        draft.toolsText = tools

        let call = Task { try await conversation.savePersona(draft, overwrite: false) }
        await waitUntil("the call is on the wire") { !fake.sent.isEmpty }
        fake.emit(
            #"{"jsonrpc":"2.0","id":1,"result":{"ok":true,"value":"user_personalities/guide","choices":[]}}"#
        )

        #expect(try await call.value == "user_personalities/guide")
        let object = try sentObject(fake)
        #expect(object["method"] as? String == "personalities.save")
        let params = try #require(object["params"] as? [String: Any])
        #expect(params["name"] as? String == "guide")
        #expect(params["instructions"] as? String == "Show the way.")
        #expect(params["greeting"] as? String == "Hi")
        #expect(params["overwrite"] as? Bool == false)
        #expect((params["voice"] as? String)?.isEmpty == true)
        #expect(params["tools_text"] as? String == tools)
        #expect(params.keys.contains("tools_text") == (tools != nil))
    }

    @Test("a delete names the personality as the app listed it")
    func deletesByIdentifier() async throws {
        let (conversation, fake) = relay()

        let call = Task { try await conversation.deletePersona(named: "user_personalities/guide") }
        await waitUntil("the call is on the wire") { !fake.sent.isEmpty }
        fake.emit(#"{"jsonrpc":"2.0","id":1,"result":{"ok":true,"choices":["default"]}}"#)
        try await call.value

        let object = try sentObject(fake)
        #expect(object["method"] as? String == "personalities.delete")
        #expect((object["params"] as? [String: Any])?["name"] as? String == "user_personalities/guide")
    }

    @Test("the app's refusals keep their reasons")
    func mapsRefusals() async throws {
        let (conversation, fake) = relay()

        let call = Task { try await conversation.deletePersona(named: "default") }
        await waitUntil("the call is on the wire") { !fake.sent.isEmpty }
        fake.emit(
            #"{"jsonrpc":"2.0","id":1,"error":{"code":-32000,"message":"profile_in_use","#
                + #""data":{"reason":"profile_in_use","choices":["default"]}}}"#
        )

        do {
            try await call.value
            Issue.record("a refusal reached the caller as a success")
        } catch let failure as ConversationFailure {
            #expect(failure.reason == .profileInUse)
        }
        #expect(ConversationReason("profile_exists") == .profileExists)
        #expect(ConversationReason("invalid_name") == .invalidName)
        #expect(ConversationReason("not_deletable") == .notDeletable)
    }

    @Test("the LAN arm asks for every personality in full")
    func readsOverTheLAN() async throws {
        let sent = Recorder()
        let body = Self.catalogue.replacingOccurrences(of: "\n", with: "")
        let server = try LocalWebSocketServer { connection in
            LocalWebSocketServer.receiveText(over: connection) { text in
                sent.record(text)
                let reply = #"{"jsonrpc":"2.0","id":1,"result":"# + body + "}"
                LocalWebSocketServer.sendText(reply, over: connection)
            }
        }
        defer { server.stop() }
        let port = try await server.readyPort()
        let client = try ConversationRPCClient(address: RobotAddress(host: "127.0.0.1"), port: Int(port))

        let catalogue = try await client.personas()

        #expect(catalogue.personas.count == 2)
        #expect(sent.first?.contains("personalities.all") == true)
    }
}

@Suite("Persona draft store")
struct PersonaDraftStoreTests {
    private func store() throws -> (PersonaDraftStore, UserDefaults) {
        let suite = "PersonaDraftStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (PersonaDraftStore(defaults: defaults), defaults)
    }

    @Test("a kept draft comes back as it was written")
    func keepsADraft() throws {
        let (store, _) = try store()
        let draft = ConversationPersonaDraft(name: "guide", instructions: "Show the way.", greeting: "", voice: "coral")

        store.keep(draft)

        #expect(store.draft() == draft)
    }

    @Test("a voice alone restores the draft")
    func keepsAVoice() throws {
        let (store, _) = try store()
        let draft = ConversationPersonaDraft(voice: "coral")
        store.keep(draft)
        #expect(store.draft() == draft)
    }

    @Test("an empty draft removes the record")
    func emptyDraftClears() throws {
        let (store, _) = try store()
        store.keep(ConversationPersonaDraft(name: "guide"))

        store.keep(ConversationPersonaDraft(instructions: "   "))

        #expect(store.draft() == nil)
    }

    /// `.stored` is frozen (ADR 0004). A record of another schema reads as no draft
    /// rather than as somebody else's text.
    @Test("the record keeps its shape, and another schema reads as none")
    func recordShape() throws {
        let (store, defaults) = try store()
        store.keep(ConversationPersonaDraft(name: "guide", instructions: "x"))
        let data = try #require(defaults.data(forKey: PersonaDraftStore.key))
        let json = try #require(String(bytes: data, encoding: .utf8))
        #expect(json.contains(#""schema":1"#))
        #expect(json.contains(#""instructions":"x""#))

        let future = #"{"schema":2,"name":"guide","instructions":"x","greeting":""}"#
        defaults.set(Data(future.utf8), forKey: PersonaDraftStore.key)
        #expect(store.draft() == nil)
    }
}

/// The same polling wait the relay suites keep beside them: a private helper per file.
private func waitUntil(
    _ description: String,
    timeout: Duration = .seconds(10),
    _ condition: () -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting until \(description)", sourceLocation: sourceLocation)
}
