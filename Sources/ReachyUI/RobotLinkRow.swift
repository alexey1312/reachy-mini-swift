import ReachyDesign
import ReachyKit
import SwiftUI

/// The first row of the Robot tab: Reachy's face, and how the link to the robot is.
struct RobotLinkRow: View {
    let session: RobotSession
    let conversation: ConversationModel?

    var body: some View {
        HStack {
            RobotStatusFace(session: session, conversation: conversation)
            // The face takes the width that a long state needs. In German the title broke
            // inside its one word, so a state that does not fit goes under the title.
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer()
                    state
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    title
                    HStack { state }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // The state is the row's value, not its label. Left to the row, its glyph
        // took the row's icon column, 18 pt from the word, and the separator
        // started under the word instead of at the row's inset.
        .labelStyle(.reachyInline)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    private var title: some View {
        Text(.reachy("Link"))
    }

    @ViewBuilder
    private var state: some View {
        if case .unreachable = session.phase {
            Label(.reachy("Unreachable — reconnecting…"), systemImage: "wifi.exclamationmark")
                .foregroundStyle(Tone.warning.style)
        } else if !session.isBackendRunning {
            // Reachable but not drivable: claiming a green "Connected" here
            // is what sent users looking for a network problem they don't have.
            Label(.reachy("Motors and camera off"), systemImage: "exclamationmark.triangle")
                .foregroundStyle(Tone.warning.style)
        } else {
            Label(.reachy("Connected"), systemImage: "checkmark.circle")
                .foregroundStyle(Tone.success.style)
            roundTrip
        }
    }

    /// How long the robot took to answer its last status poll.
    ///
    /// In the Link row because the five tabs each carry their own bar and there is no
    /// persistent header to put it in. Absent rather than dashed when there is no
    /// figure: the branch above already says "unreachable" in words.
    ///
    /// It keeps the room of three digits. The number changes every three seconds, and at
    /// its own width a row that just fits would change its layout with it.
    @ViewBuilder
    private var roundTrip: some View {
        if let duration = session.lastRoundTrip {
            ZStack(alignment: .trailing) {
                Text(verbatim: HealthFormat.milliseconds(.milliseconds(999)))
                    .hidden()
                Text(verbatim: HealthFormat.milliseconds(duration))
                    .foregroundStyle(HealthLevel.roundTrip(duration).tone.style)
            }
            .font(Typography.status)
            .monospacedDigit()
        }
    }
}
