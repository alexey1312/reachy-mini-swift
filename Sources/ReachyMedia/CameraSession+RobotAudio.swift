import Foundation
#if os(tvOS) || os(visionOS)
    @preconcurrency import LiveKitWebRTC
#else
    @preconcurrency import WebRTC
#endif

/// What a mute of the robot's sound acts on: the remote audio track, as this device
/// plays it.
///
/// A protocol so that a test can give the session a track of its own. A real remote
/// track needs an audio m-line from a robot, and on macOS a sending audio stream starts
/// the capture device, which a test process is killed for (`LoopbackRobot`).
protocol RobotAudioOutput: AnyObject {
    var isEnabled: Bool { get set }
}

/// libwebrtc sets the output volume of a receiver to zero while its track is disabled,
/// and back to the volume it had when the track is enabled again
/// (`AudioRtpReceiver::OnChanged`). The audio unit, the audio session and the
/// microphone track do not change, so `MediaAudioSession` has nothing to do here.
extension RTCAudioTrack: RobotAudioOutput {}

/// The reader's mute of what the robot's microphone sends.
///
/// A file of its own because `CameraSession.swift` is at SwiftLint's length limit.
public extension CameraSession {
    /// Stops or starts this device playing the robot's microphone.
    ///
    /// Nothing goes to the robot: the robot still hears, a call continues, and this
    /// device's microphone keeps its state. The flag outlives the peer. A renegotiation
    /// builds a new peer with a new remote track, and `adoptRobotAudio(_:)` applies the
    /// flag to that track when it arrives.
    func setRobotAudioMuted(_ muted: Bool) {
        isRobotAudioMuted = muted
        robotAudio?.isEnabled = !muted
    }
}

extension CameraSession {
    /// Keeps the remote audio track of a new peer and applies the mute to it. Nil, for an
    /// offer with no audio, clears the track of the previous peer.
    func adoptRobotAudio(_ output: (any RobotAudioOutput)?) {
        robotAudio = output
        output?.isEnabled = !isRobotAudioMuted
    }

    /// The track that the robot's audio arrives on. With unified plan the receiver has
    /// its track as soon as the offer creates the transceiver, before the first packet,
    /// so the mute is in place before the robot is audible.
    static func robotAudio(of peer: RTCPeerConnection) -> RTCAudioTrack? {
        peer.transceivers.first { $0.mediaType == .audio }?.receiver.track as? RTCAudioTrack
    }
}
