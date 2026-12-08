import ReachyDesign
import ReachyKit
import SwiftUI

/// An app's own page for a session over the relay.
///
/// The relay does not carry the page, and the robot can still be on this device's
/// network. So the screen looks for the robot there first
/// (`RobotSession.relayedAppPage(for:identify:)`), and then shows `AppSettingsScreen`.
///
/// It looks when it opens, which is after a tap. The row that leads here asks nothing,
/// because the first request to a local address can make iOS ask for a permission.
struct RelayedAppSettingsScreen: View {
    enum Phase: Equatable {
        case looking
        /// Another network, or a network that keeps its devices apart.
        case elsewhere
        case found(URL)
    }

    let app: RobotApp
    let session: RobotSession

    @State private var phase: Phase
    @State private var attempt = 0
    @Environment(\.reachyPreviewMode) private var previewMode

    init(app: RobotApp, session: RobotSession, phase: Phase = .looking) {
        self.app = app
        self.session = session
        _phase = State(initialValue: phase)
    }

    var body: some View {
        content
            .navigationTitle(.reachy("Settings"))
        #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .task(id: attempt) { await look() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .looking:
            Color.clear
                .contentLoading(isPresented: true, title: .reachy("Looking for the robot on this network…"))
        case .elsewhere:
            ContentUnavailableView {
                Label(.reachy("Not on the robot's network"), systemImage: "wifi.slash")
            } description: {
                Text(.reachy("Connect this device to the same Wi-Fi network as the robot, then try again."))
            } actions: {
                Button(.reachy("Try again")) {
                    phase = .looking
                    attempt += 1
                }
            }
        case let .found(url):
            AppSettingsScreen(url: url)
        }
    }

    /// A page that was found stays: coming back to this screen must not take a form away
    /// that somebody is filling in.
    private func look() async {
        guard !previewMode, phase == .looking else { return }
        let url = await session.relayedAppPage(for: app)
        guard !Task.isCancelled else { return }
        phase = url.map(Phase.found) ?? .elsewhere
    }
}
