import Foundation
@testable import ReachyKit
import Testing

/// Calls the conversation app's own tool methods, which a script serves on this machine with
/// no keys and no robot. It runs only when `REACHY_CONVERSATION_APP_PORT` names the port, and
/// `REACHY_TEST_MCP_URL` an MCP server that wants the token `REACHY_TEST_MCP_TOKEN`.
@Suite(
    "Conversation app methods",
    .enabled(if: ProcessInfo.processInfo.environment["REACHY_CONVERSATION_APP_PORT"] != nil)
)
@MainActor
struct ConversationAppIntegrationTests {
    private static let environment = ProcessInfo.processInfo.environment

    @Test("install, turn on, turn off and remove a server with a token")
    func wholeLife() async throws {
        let port = try #require(Self.environment["REACHY_CONVERSATION_APP_PORT"].flatMap(Int.init))
        let url = try #require(Self.environment["REACHY_TEST_MCP_URL"])
        let token = try #require(Self.environment["REACHY_TEST_MCP_TOKEN"])
        let address = RobotAddress(host: "127.0.0.1")
        let connection = try RobotConnection(address: address)
        let session = RobotSession { _ in connection }
        session.client = connection
        session.link = .lan(address)
        let app = RobotApp.preview(
            name: "reachy_mini_conversation_app", installed: true, customAppURL: "http://0.0.0.0:\(port)/"
        )
        func request(_ token: String) throws -> ConversationToolSourceRequest {
            try .server(
                ConversationServerAddress(url), alias: "test home",
                token: ConversationServerToken(token), allowsPlainHTTP: false
            )
        }

        #expect(try await session.conversationTakesToolServers(in: app))
        let before = try await session.conversationToolAccess(for: nil, in: app)
        #expect(before.isEditable && !before.available.isEmpty)

        let refused = await #expect(throws: ConversationFailure.self) {
            try await session.addConversationToolSource(request("wrong-token"), in: app)
        }
        #expect(refused?.reason == .toolSourceInstallFailed)
        #expect(!String(reflecting: refused).contains("wrong-token"))

        let wanted = try request(token)
        let added = try await session.addConversationToolSource(wanted, in: app)
        #expect(added.contains(wanted.name))

        let offered = try await session.conversationToolAccess(for: before.profile, in: app)
        let tool = try #require(offered.available.first { $0.source == wanted.name })
        #expect(tool.kind == .source && !offered.enabled.contains(tool.id))

        let on = try await session.changeConversationTools([tool.id: true], for: before.profile, in: app)
        #expect(on.enabled.contains(tool.id) && on.isCustomized)
        let removed = try await session.removeConversationToolSource(named: wanted.name, in: app)
        #expect(!removed.contains(wanted.name))
        let after = try await session.conversationToolAccess(for: before.profile, in: app)
        #expect(!after.enabled.contains(tool.id) && !after.unavailable.contains(tool.id))
        let reset = try await session.resetConversationTools(for: before.profile, in: app)
        #expect(!reset.isCustomized)
    }
}
