import Foundation
import ReachyJSON
@testable import ReachyKit
import Testing

/// `conversation.status` as the conversation app answers it, decoded through the
/// codec the RPC client uses.
@Suite("Conversation backend status")
struct ConversationBackendStatusTests {
    private func decode(_ json: String) throws -> ConversationBackendStatus {
        try JSONCodec.daemon.decode(ConversationBackendStatus.self, from: Data(json.utf8))
    }

    @Test("a backend that says it is not connected reads as not connected")
    func reportsAConnectingBackend() throws {
        let status = try decode("""
        {"can_proceed": true, "backend_connected": false,
         "backend_connection_state": "connecting", "backend_error": null}
        """)
        #expect(status.canProceed)
        #expect(status.isConnected == false)
        #expect(status.connectionState == "connecting")
    }

    /// The screen goes live only on a connected backend, so a missing flag must not
    /// read as "not connected" — that would hold a working app on "preparing" for the
    /// whole startup budget and then call it not configured.
    @Test("an answer without the flag reads as connected")
    func missingFlagIsConnected() throws {
        let status = try decode(#"{"can_proceed": true}"#)
        #expect(status.isConnected)
    }

    /// The fields app 1.2.0 adds, as its `_rpc_status` builds them.
    @Test("the settings of app 1.2.0 are read")
    func readsTheSettings() throws {
        let status = try decode("""
        {"can_proceed": true, "has_hf_connection": false, "personality": "user_personalities/noir",
         "voice": "Aiden", "language": "auto", "memory_enabled": true, "vision_enabled": false,
         "local_vad_enabled": true}
        """)
        #expect(status.hasHuggingFaceConnection == false)
        #expect(status.personality == "user_personalities/noir")
        #expect(status.voice == "Aiden")
        #expect(status.language == "auto")
        #expect(status.isMemoryEnabled == true)
        #expect(status.isVisionEnabled == false)
    }

    /// An older app sends none of them, and absent is never read as off.
    @Test("an older answer leaves the settings unknown")
    func olderAnswerLeavesSettingsUnknown() throws {
        let status = try decode(#"{"can_proceed": true}"#)
        #expect(status.hasHuggingFaceConnection == nil)
        #expect(status.language == nil)
        #expect(status.isMemoryEnabled == nil)
        #expect(status.isVisionEnabled == nil)
    }
}
