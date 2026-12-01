import ReachyDesign
import ReachyKit
import SwiftUI

/// Connecting, with the whole screen to do it in.
///
/// A tab bar over an unconnected robot offered four destinations that could not
/// answer anything; removing it is what lets this flow use the full width and a
/// large title.
///
/// `progress` is handed down rather than made here. It has to outlive this view:
/// the root replaces the gate the moment the phase turns `.connected`, and the
/// whole point of the model is to decide when that may happen.
struct ConnectGate: View {
    let session: RobotSession
    let router: ReachyRouter
    let progress: ConnectProgressModel

    var body: some View {
        @Bindable var router = router
        return NavigationStack {
            ConnectionScreen(
                session: session,
                progress: progress,
                showRemoteRobots: { router.showsRemoteRobots = true },
                showPermissions: { router.showsPermissions = true },
                showHelp: { router.showsHelp = true }
            )
            .readablePage()
            .navigationTitle(.reachy("Connect"))
            .hfAccountToolbar(isPresented: $router.showsAccount)
        }
        // The update screen held the display on, and the first reconnect attempt
        // replaces it. The robot can take two minutes to come back.
        .keepsScreenAwake(session.isReconnectingAfterUpdate)
    }
}

extension View {
    /// A grouped page held to a readable width, centred, with the page's own
    /// backdrop either side.
    ///
    /// A `Form` left to itself fills a 1024 pt iPad, and rows a metre wide with
    /// three words in them read as a broken layout — the gate learned that first,
    /// and the four tab forms had the same rows at the same width. Constraining
    /// the form leaves its grouped backdrop as a column with the window's own
    /// background either side; `groupedPageBackground` is the same semantic style
    /// the form paints, so the two cannot disagree — the trap `AGENTS.md` records
    /// is a *pinned* colour, and there is none here. Nothing changes on a phone,
    /// which is narrower than the limit.
    func readablePage() -> some View {
        frame(maxWidth: Metrics.readableForm)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .groupedPageBackground()
    }

    /// The backdrop a grouped `Form` paints for itself, behind a whole page — and the
    /// word to every `.page` surface on it that this is the backdrop to match.
    ///
    /// Only iOS has one to paint: `.formStyle(.grouped)` on macOS lays out against
    /// the window's own background and has nothing to match. The word goes out on
    /// both, and on macOS `PageBackdrop.grouped` is `.background`, as before.
    func groupedPageBackground() -> some View {
        #if os(iOS)
            background(PageBackdrop.grouped.style)
                .environment(\.reachyPageBackdrop, .grouped)
        #else
            environment(\.reachyPageBackdrop, .grouped)
        #endif
    }
}
