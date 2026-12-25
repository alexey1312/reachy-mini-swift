import ReachyDesign
import ReachyKit
import SwiftUI

/// Reachy's face above the transcript.
///
/// **Always mounted, at one height.** A turn changes several times in one exchange, so a
/// strip that came and went would move the text under the reader's eyes.
///
/// The surface is the page's own background, and not the control bar's scrim: its one job
/// is to hide the lines that pass under it, and a second glass bar under the title would
/// also announce itself.
///
/// A view of its own because it reads `model.level`: the level changes fifteen times a
/// second, and it redraws this strip instead of the screen around it.
struct ConversationFaceStrip: View {
    let session: RobotSession
    let model: ConversationModel

    var body: some View {
        let pose = ReachyFaceState.conversationPose(session: session, model: model)
        ReachyFace(pose, level: ReachyFaceState.level(model.level, for: pose))
            .padding(Space.xs)
            .frame(maxWidth: .infinity)
            .frame(height: Metrics.height)
            .reachySurface(.page, ignoringSafeArea: .horizontal)
    }

    private enum Metrics {
        static let height: CGFloat = 64
    }
}
