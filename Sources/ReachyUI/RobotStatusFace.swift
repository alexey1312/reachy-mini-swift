import ReachyDesign
import ReachyKit
import SwiftUI

/// Reachy's face at the head of the Robot tab's Link row.
///
/// A view of its own, so that a turn of the conversation redraws this face and not the
/// form around it. It is there in every state of the row, unlike the power row below,
/// which gives its place to a spinner while the robot wakes up.
struct RobotStatusFace: View {
    let session: RobotSession
    let conversation: ConversationModel?

    var body: some View {
        ReachyFace(ReachyFaceState.pose(session: session, conversation: conversation))
            .frame(width: Metrics.side, height: Metrics.side)
    }

    private enum Metrics {
        static let side: CGFloat = 44
    }
}
