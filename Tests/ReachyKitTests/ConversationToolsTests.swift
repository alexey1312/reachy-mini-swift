import Foundation
import ReachyJSON
@testable import ReachyKit
import Testing

/// The tool methods of the conversation app. The JSON has the shapes of app 1.3.1
/// (`profile_tool_routes.py`, `tool_space_routes.py`).
@Suite("Conversation tools")
struct ConversationToolsTests {
    private func decode<Value: Decodable>(_: Value.Type, _ json: String) throws -> Value {
        try JSONCodec.daemon.decode(Value.self, from: Data(json.utf8))
    }

    @Test("the tools of a personality are read with their kinds")
    func readsAccess() throws {
        let access = try decode(ConversationToolAccess.self, """
        {"profile":"default","is_active":true,"overridden":true,"editable":true,
         "profiles":[{"id":"default","active":true},{"id":"guide","active":false}],
         "enabled_tools":["dance","gone__tool"],
         "available_tools":[
           {"id":"dance","kind":"shared","source":"Built-in","description":""},
           {"id":"mine","kind":"external","source":"External","description":"My tool"},
           {"id":"hass__HassTurnOn","kind":"tool_space","source":"hass","description":"Turns on a device"},
           {"id":"new","kind":"something_else","source":"","description":""}],
         "unavailable_enabled_tools":["gone__tool"],"message":"Saved."}
        """)

        #expect(access.isActive && access.isCustomized && access.isEditable)
        #expect(access.profiles.map(\.isActive) == [true, false])
        #expect(access.available.map(\.kind) == [.builtIn, .external, .source, .unknown("something_else")])
        #expect(access.available[2].source == "hass")
        #expect(access.unavailable == ["gone__tool"])
    }

    @Test("a reply with only the name of the personality still reads")
    func readsSparseReplies() throws {
        let access = try decode(ConversationToolAccess.self, #"{"profile":"default"}"#)
        #expect(access.enabled.isEmpty && access.isEditable)
        #expect(try decode(ConversationToolSources.self, "{}").sources.isEmpty)
    }

    @Test("a source with no slash in its name is a server")
    func readsSources() throws {
        let sources = try decode(ConversationToolSources.self, """
        {"spaces":[{"slug":"hass","private":false,"tool_count":21},
                   {"slug":"example/search-tool","private":true,"tool_count":1}],"editable":false}
        """)
        #expect(sources.sources.map(\.isServer) == [true, false])
        #expect(sources.sources.map(\.toolCount) == [21, 1])
        #expect(!sources.isEditable)
    }

    @Test("a change keeps the order and the tools it does not name")
    func appliesChanges() {
        let access = ConversationToolAccess(profile: "a", enabled: ["dance", "gone", "camera"])
        #expect(access.enabled(applying: ["dance": false, "remember": true, "camera": true])
            == ["gone", "camera", "remember"])
    }

    // MARK: The address

    @Test("an address that the app takes", arguments: [
        ("https://example.com/mcp", false),
        ("http://homeassistant.local:8123/api/mcp/assist", true),
        ("http://192.168.1.20:8123/mcp", true),
        ("http://[fe80::1]/mcp", true),
        ("http://localhost:8123/mcp", false),
        ("http://127.0.0.1/mcp", false),
        ("  https://example.com/mcp\n", false),
    ])
    func takesAddress(text: String, isReadable: Bool) throws {
        let address = try ConversationServerAddress(text)
        #expect(address.isReadableOnNetwork == isReadable)
        #expect(address.url == text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test("an address that is refused before it is sent", arguments: [
        ("", ConversationServerAddress.Problem.notAnAddress),
        ("example.com/mcp", .notAnAddress),
        ("ftp://example.com", .notAnAddress),
        ("https://", .notAnAddress),
        ("https://user:secret@example.com/mcp", .holdsCredentials),
        ("https://user@example.com/mcp", .holdsCredentials),
        ("http://example.com/mcp", .needsHTTPS),
        ("http://8.8.8.8/mcp", .needsHTTPS),
        ("http://[::ffff:8.8.8.8]/mcp", .needsHTTPS),
        ("http://homeassistant.local.example.com/mcp", .needsHTTPS),
    ])
    func refusesAddress(text: String, problem: ConversationServerAddress.Problem) {
        #expect(throws: problem) { try ConversationServerAddress(text) }
    }

    @Test("a name becomes what the app makes of it", arguments: [
        ("home", "home"), ("My Home!", "My_Home"), ("__a--b__", "a_b"), ("3d printer", "space_3d_printer"),
        ("дом", nil), ("", nil),
    ] as [(String, String?)])
    func alias(text: String, name: String?) {
        #expect(ConversationServerAddress.alias(from: text) == name)
    }

    @Test("an address in a message loses what can be secret")
    func redacts() {
        #expect(ConversationServerAddress.redacting(
            "Invalid MCP URL 'https://me:pw@example.com/mcp?key=abc#x'. See https://example.com/help."
        ) == "Invalid MCP URL 'https://example.com/mcp'. See https://example.com/help.")
    }

    @Test("a token is one word")
    func tokenRules() {
        #expect(ConversationServerToken(" abc.def ")?.value == "abc.def")
        #expect(ConversationServerToken("Bearer abc") == nil)
        #expect(ConversationServerToken("a\nb") == nil)
        #expect(ConversationServerToken("a\u{7}b") == nil)
        #expect(ConversationServerToken("  ") == nil)
    }
}
