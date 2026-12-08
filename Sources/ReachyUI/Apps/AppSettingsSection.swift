import ReachyDesign
import ReachyKit
import SwiftUI

/// The row that leads to a running app's own page, on either link.
///
/// **Only while the app runs**, because the process serving that page is the process that
/// would have died — a crashed app takes its settings down with it, which is at its worst
/// exactly when a bad setting is what crashed it. And only while the robot answers, so
/// the row does not lead to a spinner that can never resolve.
struct AppSettingsSection: View {
    let status: RobotAppStatus?
    let session: RobotSession
    let isReachable: Bool

    var body: some View {
        if let status, status.state == .running, isReachable {
            if let url = session.appSettingsURL(for: status.app) {
                row(footer: .reachy("The app's own page, served by the robot on this network.")) {
                    AppSettingsScreen(url: url)
                }
            } else if session.offersRelayedAppPage(for: status.app) {
                row(footer: .reachy("The app's own page. It opens when this device is on the robot's network.")) {
                    RelayedAppSettingsScreen(app: status.app, session: session)
                }
            }
        }
    }

    private func row(
        footer: LocalizedStringResource,
        @ViewBuilder destination: () -> some View
    ) -> some View {
        Section {
            NavigationLink(destination: destination) {
                Label(.reachy("Settings"), systemImage: "slider.horizontal.3")
            }
        } footer: {
            Text(footer)
        }
    }
}
