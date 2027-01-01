import Foundation
import ReachyKit
import ReachyMedia

/// The robot's WebRTC data channel on the LAN, opened to carry one call that holds a secret
/// (`RobotSession.openEncryptedConversation`).
///
/// The app's own socket is plain `ws://` there. The data channel is encrypted, and the
/// daemon's relay behind it reaches the same app.
@MainActor
enum EncryptedConversationLink {
    static let openingDeadline: Duration = .seconds(8)

    /// A camera that runs already lends its channel. A second session would take the audio
    /// session from it when it stops (`MediaAudioSession`), and on the LAN nothing else
    /// reads that channel.
    static func open(_ address: RobotAddress, runningCamera camera: CameraSession?) async -> EncryptedConversation? {
        if let camera {
            guard await camera.waitUntilControlOpens(within: openingDeadline) else { return nil }
            return try? EncryptedConversation(client: RemoteRobotConnection(channel: camera.dataChannel), close: {})
        }
        guard let link = try? RemoteRobotLink(address: address) else { return nil }
        // The session brings the robot's microphone with it, and nobody asked to hear it.
        link.camera.setRobotAudioMuted(true)
        link.start()
        guard await link.waitUntilOpen(within: openingDeadline),
              let conversation = try? EncryptedConversation(client: link.client, close: { link.stop() })
        else {
            link.stop()
            return nil
        }
        return conversation
    }
}
