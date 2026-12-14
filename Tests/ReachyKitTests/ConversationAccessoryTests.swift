import Foundation
import Network
@testable import ReachyKit
import Testing

/// The NFC hats of conversation app 1.3.0 on the wire, over the LAN and over the relay.
@Suite("Conversation accessories", .timeLimit(.minutes(1)))
struct ConversationAccessoryTests {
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

    private struct Request {
        let method: String?
        let params: [String: Any]
        let id: Int
    }

    private static func request(_ frame: String) throws -> Request {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
        return try Request(
            method: object["method"] as? String,
            params: object["params"] as? [String: Any] ?? [:],
            id: #require(object["id"] as? Int)
        )
    }

    /// The object `rfid.status` answers and `rfid.tag` carries, as the app builds it.
    private static func payload(_ accessory: String) -> String {
        #"{"connected":true,"enabled":true,"port":"/dev/ttyAMA3","driver_available":true,"#
            + #""error":null,"error_code":null,"accessory":\#(accessory)}"#
    }

    private func announced(_ accessory: String) -> ConversationEvent? {
        let frame = #"{"jsonrpc":"2.0","method":"rfid.tag","params":\#(Self.payload(accessory))}"#
        return ConversationEvent.decoded(from: Data(frame.utf8))
    }

    // MARK: What is on the reader

    @Test("each state the app sends reads as one of ours", arguments: [
        (#"{"state":"unavailable","personality":null,"content":null}"#, ConversationAccessory.noReader),
        (#"{"state":"none","personality":null,"content":null}"#, .empty),
        (#"{"state":"blank","personality":null,"content":null}"#, .blank),
        (
            #"{"state":"known","personality":"chef_bot_appetit","content":"x"}"#,
            .linked("chef_bot_appetit")
        ),
        (#"{"state":"unknown","personality":null,"content":"x"}"#, .unrecognized),
        (#"{"state":"unknown","personality":null,"content":null}"#, .unrecognized),
    ])
    func decodesStates(json: String, expected: ConversationAccessory) {
        #expect(announced(json) == .accessory(expected))
    }

    @Test("a state this build does not know is kept as it is, and is not a hat")
    func keepsAnUnknownState() {
        #expect(announced(#"{"state":"charging"}"#) == .accessory(.unknown("charging")))
        #expect(!ConversationAccessory.unknown("charging").isOnReader)
    }

    /// There is no name to show and none to compare, so it is a tag this client cannot use.
    @Test("a link that names no personality is not a link")
    func linkWithoutAName() {
        #expect(announced(#"{"state":"known","personality":null}"#) == .accessory(.unrecognized))
    }

    @Test("a frame with no accessory announces nothing")
    func emptyFrame() {
        let frame = #"{"jsonrpc":"2.0","method":"rfid.tag","params":{"connected":true}}"#
        #expect(ConversationEvent.decoded(from: Data(frame.utf8)) == nil)
    }

    // MARK: The relay

    /// The relay subscribes per method, so a method left out of the list never arrives.
    @Test("a hat put on arrives over the relay")
    func relaysAHat() async {
        let channel = FakeDataChannel(replies: [:], isOpen: true)
        let conversation = RemoteConversation(
            control: RemoteControlChannel(channel: channel, timeout: .seconds(5), openingTimeout: .seconds(5))
        )

        var events = conversation.events().makeAsyncIterator()
        #expect(await events.next() == .opened)
        await waitUntil("the channel is being read") { channel.isListening }
        channel.emit(
            #"{"jsonrpc":"2.0","method":"rfid.tag","params":"#
                + Self.payload(#"{"state":"blank","personality":null,"content":null}"#) + "}"
        )

        #expect(await events.next() == .accessory(.blank))
    }

    /// The channel gives up after 100 ms here, and the app answers later than that, as it
    /// does when the daemon writes a tag. Only a budget of the call's own gets the answer.
    @Test("a link over the relay waits longer than an ordinary call")
    func relayWaitsForAWrite() async throws {
        let channel = FakeDataChannel(replies: [:], isOpen: true)
        let conversation = RemoteConversation(
            control: RemoteControlChannel(
                channel: channel,
                timeout: .milliseconds(100),
                openingTimeout: .seconds(5)
            )
        )

        let call = Task { try await conversation.linkAccessory(to: "user_personalities/guide") }
        await waitUntil("the call is on the wire") { !channel.sent.isEmpty }
        try await Task.sleep(for: .milliseconds(400))
        channel.emit(
            #"{"jsonrpc":"2.0","id":1,"result":{"ok":true,"personality":"user_personalities/guide","written":true}}"#
        )

        try await call.value
        #expect(channel.sent.count == 1)
        let request = try Self.request(#require(channel.sent.first))
        #expect(request.method == "rfid.link_tag")
        #expect(request.params["personality"] as? String == "user_personalities/guide")
    }

    // MARK: The LAN

    /// Answers each call with `result`, after `delay`, and records the request.
    private func server(
        recording sent: Recorder,
        after delay: Duration = .zero,
        result: String
    ) throws -> LocalWebSocketServer {
        try LocalWebSocketServer { connection in
            LocalWebSocketServer.receiveText(over: connection) { text in
                sent.record(text)
                guard let id = try? Self.request(text).id else { return }
                Task {
                    try? await Task.sleep(for: delay)
                    LocalWebSocketServer.sendText(
                        #"{"jsonrpc":"2.0","id":\#(id),"result":\#(result)}"#,
                        over: connection
                    )
                }
            }
        }
    }

    private func client(port: UInt16, replyTimeout: Duration = .seconds(5)) throws -> ConversationRPCClient {
        var configuration = ConversationRPCClient.Configuration()
        configuration.replyTimeout = replyTimeout
        return try ConversationRPCClient(
            address: RobotAddress(host: "127.0.0.1"),
            port: Int(port),
            configuration: configuration
        )
    }

    @Test("the status answers what is on the reader")
    func readsTheStatus() async throws {
        let sent = Recorder()
        let server = try server(
            recording: sent,
            result: Self.payload(#"{"state":"known","personality":"captain_circuit","content":"x"}"#)
        )
        defer { server.stop() }

        let accessory = try await client(port: server.readyPort()).accessory()

        #expect(accessory == .linked("captain_circuit"))
        #expect(try Self.request(#require(sent.first)).method == "rfid.status")
    }

    /// The LAN half of the budget: the client gives up after 100 ms by default.
    @Test("an erase over the LAN waits longer than an ordinary call, and is never a full one")
    func lanWaitsForAnErase() async throws {
        let sent = Recorder()
        let server = try server(
            recording: sent,
            after: .milliseconds(400),
            result: #"{"ok":true,"message":"Accessory erased."}"#
        )
        defer { server.stop() }

        try await client(port: server.readyPort(), replyTimeout: .milliseconds(100)).eraseAccessory()

        let request = try Self.request(#require(sent.first))
        #expect(request.method == "rfid.erase")
        #expect(request.params["full"] as? Bool == false)
    }

    /// The app waits 12 s for a write and 30 s for an erase. A client that gives up first
    /// reports a failure for a tag that the robot then writes.
    @Test("the budgets outlast the app's own")
    func budgets() {
        #expect(ConversationAccessory.linkTimeout > .seconds(12))
        #expect(ConversationAccessory.eraseTimeout > .seconds(30))
    }
}
