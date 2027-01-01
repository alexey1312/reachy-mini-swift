import Foundation
@testable import ReachyKit
import Testing

/// The session's half of the tools: which link carries a call, and where a token can go.
///
/// A robot is not here. Both links are fakes, and `ConversationAppIntegrationTests` runs the
/// app's own methods.
@MainActor
@Suite("Conversation tool calls", .timeLimit(.minutes(1)))
struct ConversationToolCallTests {
    /// Made for this test. No server knows it.
    private static let secret = "test-only-5f1c9a7e"
    private static let app = RobotApp.preview(name: "reachy_mini_conversation_app", installed: true)

    /// Answers each method of the app from a table, on any link.
    private final class Robot: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [String: String]
        private var calls: [(method: String, params: [String: Any])] = []

        init(_ answers: [String: String]) {
            self.answers = answers
        }

        var methods: [String] { lock.withLock { calls.map(\.method) } }

        func params(of method: String) -> [String: Any]? {
            lock.withLock { calls.last { $0.method == method }?.params }
        }

        func answer(_ frame: String) -> String? {
            guard let object = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any],
                  let method = object["method"] as? String, let id = object["id"]
            else { return nil }
            return lock.withLock {
                calls.append((method, object["params"] as? [String: Any] ?? [:]))
                let quoted = id is String ? "\"\(id)\"" : "\(id)"
                return answers[method].map { #"{"jsonrpc":"2.0","id":\#(quoted),\#($0)}"# }
            }
        }
    }

    /// A data channel with that robot behind it.
    private final class Channel: RemoteDataChannel, @unchecked Sendable {
        let robot: Robot
        private let lock = NSLock()
        private var listener: AsyncStream<String>.Continuation?

        init(_ robot: Robot) { self.robot = robot }

        var isOpen: Bool { true }

        /// The last one to ask gets the messages, as on the real channel.
        func messages() -> AsyncStream<String> {
            let (stream, continuation) = AsyncStream<String>.makeStream()
            lock.withLock { listener = continuation }
            return stream
        }

        func send(_ text: String) async throws {
            guard let answer = robot.answer(text) else { return }
            _ = lock.withLock { listener?.yield(answer) }
        }
    }

    private static func error(_ reason: String, _ message: String) -> String {
        #""error":{"code":-32000,"message":"\#(message)","data":{"reason":"\#(reason)"}}"#
    }

    private static let installed =
        #""result":{"spaces":[{"slug":"home","private":false,"tool_count":2}],"editable":true}"#
    private static let takesServers = error("tool_space_not_installed", "MCP server is not installed.")
    private static let isOlder = error(
        "invalid_tool_space_slug", "Invalid Space slug 'https://hey-reachy.invalid/mcp'. Expected owner/space-name."
    )

    private func relay(_ robot: Robot) -> RobotSession {
        let client = ScriptedConversationClient(channel: Channel(robot))
        let session = RobotSession { _ in client }
        session.client = client
        return session
    }

    private func request(
        _ address: String = "https://example.com/mcp",
        token: String? = ConversationToolCallTests.secret
    ) throws -> ConversationToolSourceRequest {
        try .server(
            ConversationServerAddress(address),
            alias: "home",
            token: token.flatMap(ConversationServerToken.init),
            allowsPlainHTTP: false
        )
    }

    // MARK: Relay

    @Test("a change is made to the list that the robot has now")
    func changesTheCurrentList() async throws {
        let reply = #""result":{"profile":"a","enabled_tools":["dance","camera"]}"#
        let robot = Robot(["profile_tools.get": reply, "profile_tools.save": reply])

        try await relay(robot).changeConversationTools(["dance": false, "remember": true], for: "a", in: Self.app)

        #expect(robot.methods == ["profile_tools.get", "profile_tools.save"])
        #expect(robot.params(of: "profile_tools.save")?["profile"] as? String == "a")
        #expect(robot.params(of: "profile_tools.save")?["enabled_tools"] as? [String] == ["camera", "remember"])
    }

    @Test("a server goes out with its name, its token and the answer about plain HTTP")
    func addsServer() async throws {
        let robot = Robot(["tool_spaces.remove": Self.takesServers, "tool_spaces.add": Self.installed])

        let sources = try await relay(robot).addConversationToolSource(request(), in: Self.app)

        #expect(sources.contains("home"))
        #expect(robot.methods == ["tool_spaces.remove", "tool_spaces.add"])
        let params = try #require(robot.params(of: "tool_spaces.add"))
        #expect(params["slug"] as? String == "https://example.com/mcp")
        #expect(params["alias"] as? String == "home")
        #expect(params["token"] as? String == Self.secret)
        #expect(params["allow_insecure_http"] as? Bool == false)
    }

    @Test("an app before 1.3.1 never gets the token")
    func olderAppGetsNoToken() async throws {
        let robot = Robot(["tool_spaces.remove": Self.isOlder, "tool_spaces.add": Self.installed])
        let session = relay(robot)

        #expect(try await !session.conversationTakesToolServers(in: Self.app))
        await #expect(throws: ConversationToolError.serversUnsupported) {
            try await session.addConversationToolSource(request(), in: Self.app)
        }
        #expect(!robot.methods.contains("tool_spaces.add"))
    }

    @Test("an app before 1.0 says that it has no such method")
    func oldestApp() async {
        let robot = Robot(["profile_tools.get": #""error":{"code":-32601,"message":"Method not found"}"#])
        await #expect(throws: ConversationFailure.methodNotFound) {
            try await relay(robot).conversationToolAccess(for: nil, in: Self.app)
        }
    }

    @Test("a Space needs no question about servers")
    func addsSpace() async throws {
        let robot = Robot(["tool_spaces.add": Self.installed])
        try await relay(robot).addConversationToolSource(.space("example/search-tool"), in: Self.app)
        #expect(robot.methods == ["tool_spaces.add"])
        #expect(robot.params(of: "tool_spaces.add")?.keys.sorted() == ["slug"])
    }

    // MARK: The local network

    /// A session on the LAN whose app answers on a plain socket, for real.
    private func onLAN(
        _ robot: Robot,
        host: String,
        _ body: (RobotSession, RobotApp) async throws -> Void
    ) async throws {
        let server = try LocalWebSocketServer { connection in
            LocalWebSocketServer.receiveText(over: connection) { text in
                if let answer = robot.answer(text) { LocalWebSocketServer.sendText(answer, over: connection) }
            }
        }
        defer { server.stop() }
        let port = try await server.readyPort()
        let address = RobotAddress(host: "127.0.0.1")
        let connection = try RobotConnection(address: address)
        let session = RobotSession { _ in connection }
        session.client = connection
        // The socket goes to this machine; the session is told the address of a robot.
        session.link = .lan(RobotAddress(host: host))
        let app = RobotApp.preview(
            name: "reachy_mini_conversation_app", installed: true, customAppURL: "http://0.0.0.0:\(port)/"
        )
        try await body(session, app)
    }

    /// The first call closes the socket that it alone needed. The second one opens another,
    /// and the end of the first must not fail it.
    @Test("a change reads and saves on one channel of the local network", arguments: 0 ..< 20)
    func twoCallsInARow(_: Int) async throws {
        let reply = #""result":{"profile":"a","enabled_tools":["dance"]}"#
        let plain = Robot(["profile_tools.get": reply, "profile_tools.save": reply])
        try await onLAN(plain, host: "192.168.1.9") { session, app in
            try await session.changeConversationTools(["dance": false], for: "a", in: app)
            #expect(plain.methods == ["profile_tools.get", "profile_tools.save"])
        }
    }

    private func encrypted(_ robot: Robot, closed: @escaping @MainActor () -> Void = {}) -> OpenEncryptedConversation {
        { _ in try? EncryptedConversation(client: ScriptedConversationClient(channel: Channel(robot)), close: closed) }
    }

    @Test("on the LAN the token takes the encrypted link, and the plain socket never has it")
    func tokenTakesEncryptedLink() async throws {
        let plain = Robot(["tool_spaces.remove": Self.takesServers, "tool_spaces.add": Self.installed])
        let dtls = Robot(["tool_spaces.add": Self.installed])
        try await onLAN(plain, host: "192.168.1.9") { session, app in
            var closes = 0
            session.openEncryptedConversation = encrypted(dtls) { closes += 1 }
            #expect(session.conversationTokenRoute == .encryptedOnDemand)

            try await session.addConversationToolSource(request(), in: app)

            #expect(plain.methods == ["tool_spaces.remove"])
            #expect(dtls.methods == ["tool_spaces.add"])
            #expect(dtls.params(of: "tool_spaces.add")?["token"] as? String == Self.secret)
            #expect(closes == 1)
        }
    }

    @Test("with no encrypted link nothing goes out until the owner agrees")
    func plainLinkNeedsConsent() async throws {
        let plain = Robot(["tool_spaces.remove": Self.takesServers, "tool_spaces.add": Self.installed])
        try await onLAN(plain, host: "192.168.1.9") { session, app in
            session.openEncryptedConversation = { _ in nil }
            for secret in try [request(), request("https://example.com/mcp?key=1", token: nil)] {
                await #expect(throws: ConversationToolError.noEncryptedLink) {
                    try await session.addConversationToolSource(secret, in: app)
                }
            }
            #expect(!plain.methods.contains("tool_spaces.add"))

            try await session.addConversationToolSource(request(), allowsPlainLink: true, in: app)
            #expect(plain.params(of: "tool_spaces.add")?["token"] as? String == Self.secret)
        }
    }

    @Test("a server with no secret opens no second link")
    func noSecretUsesTheSocket() async throws {
        let plain = Robot(["tool_spaces.remove": Self.takesServers, "tool_spaces.add": Self.installed])
        try await onLAN(plain, host: "192.168.1.9") { session, app in
            session.openEncryptedConversation = { _ in
                Issue.record("opened a link for nothing")
                return nil
            }
            try await session.addConversationToolSource(request(token: nil), in: app)
            #expect(plain.methods == ["tool_spaces.remove", "tool_spaces.add"])
        }
    }

    @Test("an app on this machine needs no second link")
    func loopbackIsNoNetwork() {
        let session = RobotSession { _ in throw URLError(.cannotConnectToHost) }
        session.link = .lan(RobotAddress(host: "127.0.0.1"))
        session.openEncryptedConversation = { _ in nil }
        #expect(session.conversationTokenRoute == .encrypted)
        session.link = .lan(RobotAddress(host: "192.168.1.9"))
        #expect(session.conversationTokenRoute == .encryptedOnDemand)
        session.openEncryptedConversation = nil
        #expect(session.conversationTokenRoute == .plain)
    }

    // MARK: Where a token must not be

    @Test("no description, dump or mirror of a request has the token")
    func requestHidesToken() throws {
        let request = try request()
        var dumped = ""
        dump(request, to: &dumped)
        for text in ["\(request)", String(reflecting: request), dumped, String(describing: request.token as Any)] {
            #expect(!text.contains(Self.secret))
        }
    }

    /// The worst app: it sends back everything it got.
    @Test("an error that quotes the token and the address has neither in what a screen and the log get")
    func errorHidesToken() async throws {
        let robot = Robot([
            "tool_spaces.remove": Self.takesServers,
            "tool_spaces.add": Self.error(
                "tool_space_install_failed",
                "No 'https://example.com/mcp?key=\(Self.secret)' with \(Self.secret)"
            ),
        ])
        let failure = await #expect(throws: ConversationFailure.self) {
            try await relay(robot).addConversationToolSource(request(), in: Self.app)
        }
        let error = try #require(failure)
        // `message(for:)` is the one place that logs, and it logs the sentence it returns.
        let sentence = try #require(RobotSession.message(for: error))
        #expect(sentence.contains("https://example.com/mcp"))
        #expect(!sentence.contains(Self.secret))
        #expect(!String(reflecting: error).contains(Self.secret))
    }
}
