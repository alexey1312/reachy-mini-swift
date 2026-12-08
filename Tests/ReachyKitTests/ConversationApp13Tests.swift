import Foundation
import ReachyJSON
@testable import ReachyKit
import Testing

/// A robot whose conversation goes over a scripted data channel.
private struct ScriptedConversationClient: RobotAPIClient, ConversationClient {
    let channel: FakeDataChannel

    func makeConversation(port _: Int?) throws -> any ConversationChannel {
        RemoteConversation(
            control: RemoteControlChannel(channel: channel, timeout: .seconds(5), openingTimeout: .seconds(5))
        )
    }

    func handshake() async throws -> RobotConnection.Handshake {
        throw URLError(.cannotConnectToHost)
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        .preview()
    }

    func wakeUp() async throws -> String {
        ""
    }

    func gotoSleep() async throws -> String {
        ""
    }
}

/// What conversation app 1.3.0 changed for a client: a voice is kept by a verb of its own,
/// a change of personality is announced, and the gestures have two settings.
@Suite("Conversation app 1.3", .timeLimit(.minutes(1)))
struct ConversationApp13Tests {
    private static let app = RobotApp.preview(name: "reachy_mini_conversation_app", installed: true)

    private func waitUntil(_ description: String, _ condition: @Sendable () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            if condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("timed out waiting until \(description)")
    }

    private func request(_ frame: String) throws -> (method: String?, params: [String: Any]?) {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
        return (object["method"] as? String, object["params"] as? [String: Any])
    }

    @MainActor
    private func session(over channel: FakeDataChannel) -> RobotSession {
        let client = ScriptedConversationClient(channel: channel)
        let session = RobotSession { _ in client }
        session.client = client
        return session
    }

    // MARK: The voice

    /// From 1.3.0 `voices.apply` lasts until the next change of personality.
    @Test("a chosen voice is saved, not only applied")
    @MainActor
    func savesTheVoice() async throws {
        let channel = FakeDataChannel(replies: [:], isOpen: true)
        let session = session(over: channel)

        let call = Task { try await session.saveConversationVoice("coral", for: Self.app) }
        await waitUntil("the call is on the wire") { !channel.sent.isEmpty }
        channel.emit(#"{"jsonrpc":"2.0","id":1,"result":{"ok":true,"status":"Voice changed to coral."}}"#)

        #expect(try await call.value.status == "Voice changed to coral.")
        #expect(channel.sent.count == 1)
        let request = try request(#require(channel.sent.first))
        #expect(request.method == "voices.save")
        #expect(request.params?["voice"] as? String == "coral")
    }

    /// Up to 1.2 there is no `voices.save`, and `voices.apply` keeps the voice.
    @Test("an older app gets voices.apply")
    @MainActor
    func fallsBackToApply() async throws {
        let channel = FakeDataChannel(replies: [:], isOpen: true)
        let session = session(over: channel)

        let call = Task { try await session.saveConversationVoice("coral", for: Self.app) }
        await waitUntil("the save is on the wire") { !channel.sent.isEmpty }
        channel.emit(
            #"{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"Method not found","#
                + #""data":{"reason":"method_not_found"}}}"#
        )
        await waitUntil("the apply is on the wire") { channel.sent.count == 2 }
        channel.emit(#"{"jsonrpc":"2.0","id":2,"result":{"ok":true,"status":"Voice changed to coral."}}"#)

        #expect(try await call.value.isApplied)
        #expect(try request(channel.sent[1]).method == "voices.apply")
    }

    /// A refusal is an answer from an app that has the verb. Applying then would hide it.
    @Test("a refused save is reported, and nothing is applied behind it")
    @MainActor
    func refusedSave() async {
        let channel = FakeDataChannel(replies: [:], isOpen: true)
        let session = session(over: channel)

        let call = Task { try await session.saveConversationVoice("coral", for: Self.app) }
        await waitUntil("the save is on the wire") { !channel.sent.isEmpty }
        channel.emit(
            #"{"jsonrpc":"2.0","id":1,"error":{"code":-32000,"message":"Voice changed for this session","#
                + #""data":{"reason":"voice_save_failed"}}}"#
        )

        await #expect(throws: ConversationFailure.self) { try await call.value }
        #expect(channel.sent.count == 1)
    }

    /// Empty means "no voice of its own" from 1.3.0, and the default voice before it.
    @Test("a personality with the default voice is saved with an empty one")
    func savesTheDefaultVoice() {
        let draft = ConversationPersonaDraft(name: "guide", instructions: "Show the way.")
        #expect(draft.saveParameters(overwrite: true)["voice"] == .string(""))
    }

    // MARK: The personality

    @Test("a change of personality decodes to its identifier")
    func decodesPersonality() {
        let frame = #"{"jsonrpc":"2.0","method":"conversation.personality","#
            + #""params":{"profile":"user_personalities/guide"}}"#
        #expect(ConversationEvent.decoded(from: Data(frame.utf8)) == .personality("user_personalities/guide"))
    }

    /// The relay subscribes per method, so a method left out of the list never arrives.
    @Test("a change of personality arrives over the relay")
    func relaysPersonality() async {
        let channel = FakeDataChannel(replies: [:], isOpen: true)
        let conversation = RemoteConversation(
            control: RemoteControlChannel(channel: channel, timeout: .seconds(5), openingTimeout: .seconds(5))
        )

        var events = conversation.events().makeAsyncIterator()
        #expect(await events.next() == .opened)
        await waitUntil("the channel is being read") { channel.isListening }
        channel.emit(
            #"{"jsonrpc":"2.0","method":"conversation.personality","params":{"profile":"chef_bot_appetit"}}"#
        )

        #expect(await events.next() == .personality("chef_bot_appetit"))
    }

    // MARK: The gestures

    private func status(_ json: String) throws -> ConversationBackendStatus {
        try JSONCodec.daemon.decode(ConversationBackendStatus.self, from: Data(json.utf8))
    }

    @Test("the status carries the gestures")
    func readsTheGestures() throws {
        let status = try status(
            #"{"can_proceed": true, "gestures_enabled": true, "gestures_level": "when_sure", "nfc_connected": false}"#
        )
        #expect(status.gestures == ConversationGestures(isEnabled: true, level: .whenSure))
    }

    @Test("an older app has no gestures, which is not the same as gestures off")
    func olderAppHasNoGestures() throws {
        #expect(try status(#"{"can_proceed": true}"#).gestures == nil)
    }

    @Test("a level this build does not know is kept as it is")
    func keepsAnUnknownLevel() throws {
        let status = try status(#"{"can_proceed": true, "gestures_enabled": true, "gestures_level": "always"}"#)
        #expect(status.gestures?.level == .unknown("always"))
        #expect(status.gestures?.level?.rawValue == "always")
    }

    @Test("a level is sent by the app's own name and read back")
    func setsTheLevel() async throws {
        let channel = FakeDataChannel(replies: [:], isOpen: true)
        let conversation = RemoteConversation(
            control: RemoteControlChannel(channel: channel, timeout: .seconds(5), openingTimeout: .seconds(5))
        )

        let call = Task { try await conversation.setGesturesLevel(.everySentence) }
        await waitUntil("the call is on the wire") { !channel.sent.isEmpty }
        channel.emit(#"{"jsonrpc":"2.0","id":1,"result":{"level":"every_sentence"}}"#)

        #expect(try await call.value == .everySentence)
        let request = try request(#require(channel.sent.first))
        #expect(request.method == "gestures.set_level")
        #expect(request.params?["level"] as? String == "every_sentence")
    }
}
