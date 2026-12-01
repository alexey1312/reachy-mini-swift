import Foundation
@testable import ReachyKit
import Testing

@Suite("SignalingMessage wire format")
struct SignalingMessageTests {
    private func decode(_ json: String) throws -> SignalingMessage {
        try JSONDecoder().decode(SignalingMessage.self, from: Data(json.utf8))
    }

    private func encodeToDictionary(_ message: SignalingMessage) throws -> NSDictionary {
        let data = try JSONEncoder().encode(message)
        return try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    // MARK: - Inbound (server → client)

    @Test func decodesWelcome() throws {
        #expect(try decode(#"{"type":"welcome","peerId":"abc-123"}"#) == .welcome(peerID: "abc-123"))
    }

    @Test func decodesPeerStatusChanged() throws {
        let message = try decode(
            #"{"type":"peerStatusChanged","peerId":"p1","roles":["producer"],"meta":{"name":"reachymini"}}"#
        )
        #expect(message == .peerStatusChanged(peerID: "p1", roles: ["producer"], name: "reachymini"))
    }

    @Test func decodesPeerStatusChangedWithoutMeta() throws {
        let message = try decode(#"{"type":"peerStatusChanged","peerId":"p1","roles":[]}"#)
        #expect(message == .peerStatusChanged(peerID: "p1", roles: [], name: nil))
    }

    @Test func decodesProducerList() throws {
        let message = try decode(
            #"{"type":"list","producers":[{"id":"p1","meta":{"name":"reachymini"}},{"peerId":"p2","meta":{}}]}"#
        )
        #expect(message == .producerList([
            .init(id: "p1", name: "reachymini"),
            .init(id: "p2", name: nil),
        ]))
    }

    @Test func decodesEmptyProducerList() throws {
        #expect(try decode(#"{"type":"list","producers":[]}"#) == .producerList([]))
    }

    @Test func decodesSessionStarted() throws {
        let message = try decode(#"{"type":"sessionStarted","peerId":"p1","sessionId":"s1"}"#)
        #expect(message == .sessionStarted(peerID: "p1", sessionID: "s1"))
    }

    @Test func decodesOffer() throws {
        let message = try decode(
            #"{"type":"peer","sessionId":"s1","sdp":{"type":"offer","sdp":"v=0\r\n"}}"#
        )
        #expect(message == .sdp(sessionID: "s1", type: "offer", sdp: "v=0\r\n"))
    }

    @Test func decodesRemoteIce() throws {
        let message = try decode(
            #"{"type":"peer","sessionId":"s1","ice":{"candidate":"candidate:1","sdpMid":"0","sdpMLineIndex":0}}"#
        )
        #expect(message == .ice(sessionID: "s1", candidate: "candidate:1", sdpMLineIndex: 0, sdpMid: "0"))
    }

    @Test func decodesEndSession() throws {
        #expect(try decode(#"{"type":"endSession","sessionId":"s1"}"#) == .endSession(sessionID: "s1", reason: nil))
    }

    // MARK: - The central server's additions

    /// Over the relay an `endSession` carries why. `robot_busy_local_app` and
    /// `install_id_takeover` are different apologies, and a screen that shows one
    /// text for both is wrong half the time.
    @Test func decodesEndSessionReason() throws {
        #expect(
            try decode(#"{"type":"endSession","sessionId":"s1","reason":"local_app_started"}"#)
                == .endSession(sessionID: "s1", reason: "local_app_started")
        )
    }

    /// The refusal that arrives *instead of* a session. Central answers it in the
    /// body of the POST that asked, so it never reaches the event stream.
    @Test func decodesSessionRejected() throws {
        #expect(
            try decode(#"{"type":"sessionRejected","reason":"robot_busy","activeApp":"Hand Tracker"}"#)
                == .sessionRejected(reason: "robot_busy", activeApp: "Hand Tracker")
        )
        #expect(
            try decode(#"{"type":"sessionRejected","reason":"robot_busy"}"#)
                == .sessionRejected(reason: "robot_busy", activeApp: nil)
        )
    }

    @Test func decodesSessionStateChanged() throws {
        #expect(
            try decode(#"{"type":"sessionStateChanged","sessionId":"s1","state":"active"}"#)
                == .sessionStateChanged(sessionID: "s1", state: "active")
        )
    }

    /// A producer on central carries what a producer on the robot's own socket
    /// does not: whether it is busy, and with what.
    @Test func decodesBusyProducer() throws {
        let message = try decode(#"""
        {"type":"list","producers":[
          {"peerId":"peer-7","busy":true,"activeApp":"Hand Tracker","meta":{"name":"testbot"}}
        ]}
        """#)

        #expect(message == .producerList([
            .init(id: "peer-7", name: "testbot", isBusy: true, activeApp: "Hand Tracker"),
        ]))
    }

    /// From daemon 1.13.0 the robot says in its meta that it judges a session on its
    /// peer link. An older robot says nothing, and that reads as "no".
    @Test func decodesSessionLiveness() throws {
        let message = try decode(#"""
        {"type":"list","producers":[
          {"peerId":"peer-7","meta":{"session_liveness":"peer","session_active":true}},
          {"peerId":"peer-8","meta":{"name":"older"}}
        ]}
        """#)

        #expect(message == .producerList([
            .init(id: "peer-7", sessionLiveness: "peer"),
            .init(id: "peer-8", name: "older"),
        ]))
        guard case let .producers(producers) = CentralRelayClient.event(for: message) else {
            Issue.record("a producer list is a domain event")
            return
        }
        #expect(producers.map(\.keepsSessionOnPeerLink) == [true, false])
    }

    /// Central passes a producer's meta on as it arrives. A field of another type
    /// reads as absent, and the rest of the list stays.
    @Test("a meta field of another type does not drop the producer list")
    func toleratesAnOddMetaField() throws {
        let message = try decode(#"""
        {"type":"list","producers":[
          {"peerId":"peer-6","meta":{"session_liveness":false,"name":7}},
          {"peerId":"peer-7","meta":{"session_liveness":"peer","name":"testbot"}}
        ]}
        """#)

        #expect(message == .producerList([
            .init(id: "peer-6"),
            .init(id: "peer-7", name: "testbot", sessionLiveness: "peer"),
        ]))
    }

    @Test func decodesError() throws {
        #expect(try decode(#"{"type":"error","details":"boom"}"#) == .error(details: "boom"))
    }

    // MARK: - Robustness

    @Test func unknownTypeThrows() {
        #expect(throws: DecodingError.self) {
            try decode(#"{"type":"totallyNew","stuff":1}"#)
        }
    }

    @Test func peerWithoutSdpOrIceThrows() {
        #expect(throws: DecodingError.self) {
            try decode(#"{"type":"peer","sessionId":"s1"}"#)
        }
    }

    @Test func extraUnknownFieldsAreIgnored() throws {
        let message = try decode(#"{"type":"welcome","peerId":"x","futureField":{"a":1}}"#)
        #expect(message == .welcome(peerID: "x"))
    }

    // MARK: - Outbound (client → server)

    @Test func encodesSetPeerStatus() throws {
        let dict = try encodeToDictionary(.setPeerStatus(roles: ["listener"], name: "ReachyMini Swift"))
        #expect(dict == [
            "type": "setPeerStatus",
            "roles": ["listener"],
            "meta": ["name": "ReachyMini Swift"],
        ] as NSDictionary)
    }

    @Test func encodesListRequest() throws {
        #expect(try encodeToDictionary(.list) == ["type": "list"] as NSDictionary)
    }

    @Test func encodesStartSession() throws {
        let dict = try encodeToDictionary(.startSession(peerID: "p1"))
        #expect(dict == ["type": "startSession", "peerId": "p1"] as NSDictionary)
    }

    @Test func encodesAnswer() throws {
        let dict = try encodeToDictionary(.sdp(sessionID: "s1", type: "answer", sdp: "v=0\r\n"))
        #expect(dict == [
            "type": "peer",
            "sessionId": "s1",
            "sdp": ["type": "answer", "sdp": "v=0\r\n"],
        ] as NSDictionary)
    }

    @Test func encodesLocalIce() throws {
        let dict = try encodeToDictionary(
            .ice(sessionID: "s1", candidate: "candidate:9", sdpMLineIndex: 1, sdpMid: nil)
        )
        #expect(dict == [
            "type": "peer",
            "sessionId": "s1",
            "ice": ["candidate": "candidate:9", "sdpMLineIndex": 1],
        ] as NSDictionary)
    }

    @Test func encodesEndSession() throws {
        let dict = try encodeToDictionary(.endSession(sessionID: "s1", reason: nil))
        #expect(dict == ["type": "endSession", "sessionId": "s1"] as NSDictionary)
    }
}
