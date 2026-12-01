@testable import ReachyMedia
import Testing
@preconcurrency import WebRTC

/// The reader's mute of the robot's sound. The session is never started: a mute is a
/// flag and one track, and the track comes in through `adoptRobotAudio(_:)`, the call
/// `accept` makes with each new peer.
@MainActor
@Suite("Camera session robot audio", .timeLimit(.minutes(1)))
struct CameraSessionRobotAudioTests {
    /// A remote track that records what the session did to it.
    private final class Track: RobotAudioOutput {
        var isEnabled = true
    }

    private func session() -> CameraSession {
        CameraSession(signaling: ScriptedSignaling(), negotiationDeadline: .seconds(15))
    }

    @Test("a mute reaches the robot's track, and an unmute brings it back")
    func muteReachesTheTrack() {
        let session = session()
        let track = Track()
        session.adoptRobotAudio(track)
        #expect(track.isEnabled)

        session.setRobotAudioMuted(true)
        #expect(session.isRobotAudioMuted)
        #expect(!track.isEnabled)

        session.setRobotAudioMuted(false)
        #expect(!session.isRobotAudioMuted)
        #expect(track.isEnabled)
    }

    /// The reader can mute before the robot is audible, while the session still connects.
    @Test("a track that arrives after a mute arrives muted")
    func muteBeforeTheTrack() {
        let session = session()
        session.setRobotAudioMuted(true)

        let track = Track()
        session.adoptRobotAudio(track)
        #expect(!track.isEnabled)
    }

    /// A renegotiation is a new peer, so it brings a new remote track. The mute is the
    /// reader's and not the peer's, so the new track takes it — and the old peer's track,
    /// closed with its peer, is not written again.
    @Test("the mute survives a renegotiation, and only the new track follows it")
    func muteSurvivesANewPeer() {
        let session = session()
        let first = Track()
        session.adoptRobotAudio(first)
        session.setRobotAudioMuted(true)

        session.teardownPeer()
        let second = Track()
        session.adoptRobotAudio(second)
        #expect(!second.isEnabled)

        session.setRobotAudioMuted(false)
        #expect(second.isEnabled)
        #expect(!first.isEnabled)
    }

    /// The lookup `accept` makes, against a real peer. A receive-only transceiver sends
    /// nothing, so no capture device starts (`LoopbackRobot` says why that matters here).
    @Test("the robot's track is the receiver track of the audio transceiver")
    func readsTheAudioReceiver() throws {
        RTCInitializeSSL()
        let factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let peer = try #require(factory.peerConnection(with: configuration, constraints: constraints, delegate: nil))
        defer { peer.close() }

        let receiveOnly = RTCRtpTransceiverInit()
        receiveOnly.direction = .recvOnly
        // Video first, so the lookup has to pick the audio transceiver rather than the first one.
        peer.addTransceiver(of: .video, init: receiveOnly)
        #expect(CameraSession.robotAudio(of: peer) == nil)

        peer.addTransceiver(of: .audio, init: receiveOnly)
        let track = try #require(CameraSession.robotAudio(of: peer))
        #expect(track.kind == "audio")
        #expect(track.isEnabled)
    }
}
