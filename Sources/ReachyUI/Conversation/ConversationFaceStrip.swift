import ReachyDesign
import ReachyKit
import SwiftUI

/// Reachy's face above the transcript.
///
/// **One height, whatever the turn.** A turn changes several times in one exchange, so a
/// strip that came and went with it would move the text under the reader's eyes.
///
/// **Absent in a compact height.** An iPhone in landscape with the keyboard up has about
/// as much room for the transcript as this strip takes. That changes when the device
/// turns and never with a turn of the conversation.
///
/// The surface is the page's own background, and not the control bar's scrim: its one job
/// is to hide the lines that pass under it, and a second glass bar under the title would
/// also announce itself. It reaches the top of the screen, or those lines come out again
/// behind the title.
struct ConversationFaceStrip: View {
    let session: RobotSession
    let model: ConversationModel

    #if !os(macOS)
        @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    var body: some View {
        if hasRoom {
            let pose = ReachyFaceState.conversationPose(session: session, model: model)
            ReachyFace(pose, sound: model.voices.sound(for: pose))
                .padding(Space.xs)
                .frame(maxWidth: .infinity)
                .frame(height: Metrics.height)
                .reachySurface(.page, ignoringSafeArea: [.top, .horizontal])
        }
    }

    private var hasRoom: Bool {
        #if os(macOS)
            true
        #else
            verticalSizeClass != .compact
        #endif
    }

    private enum Metrics {
        static let height: CGFloat = 64
    }
}
