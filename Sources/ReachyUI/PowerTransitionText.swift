import ReachyDesign
import ReachyKit
import ReachyTeleop
import SwiftUI

/// A power transition in flight, wherever one can be started.
///
/// Two screens can start one now — the Robot tab's ladder, and Start on an app's
/// page, which wakes a sleeping robot before it launches anything. Both owe the
/// reader the same sentence, because seconds of nothing read as a button that did
/// not work.
///
/// **Deliberately not a Live Activity, and #123 closed the question.** The status
/// widget already draws all four transitions on the Lock Screen out of
/// `RobotPowerTransitionState`, where a per-transition window retires them; a card
/// could only ever be requested from the foreground, which is exactly where this
/// row already is. `ReachyWidgetUI/AGENTS.md` has the rest.
struct PowerTransitionRow: View {
    let transition: RobotSession.PowerTransition

    var body: some View {
        HStack {
            ProgressView()
            Text(transition.statusText)
                .foregroundStyle(.secondary)
        }
    }
}

extension RobotSession.PowerTransition {
    /// Shared by the connection stepper and the connected-robot screen, which can
    /// both be showing a backend start. The words are `caption`'s, in ReachyTeleop,
    /// because the teleop surfaces and the TV app stand down with the same sentence.
    var statusText: String {
        String(localized: caption)
    }
}
