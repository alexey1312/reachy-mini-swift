import ReachyKit
import SwiftUI

/// The store is its own destination rather than a row inside the robot screen: it
/// is somewhere a user goes back to, and a widget can open it directly.
struct AppsTab: View {
    let session: RobotSession
    let router: ReachyRouter
    let runningApp: RunningAppModel
    /// Owned by the shell so the dock's page and this screen are the same page —
    /// see `ReachyTabShell`.
    let store: AppStoreModel
    let install: AppInstallModel
    let conversation: ConversationModel
    /// Leaving a relay session is the way back to a robot that can serve the store,
    /// and only the root knows how to do it.
    let findRobot: () -> Void

    var body: some View {
        @Bindable var router = router
        return NavigationStack {
            AppStoreScreen(
                session: session,
                runningApp: runningApp,
                model: store,
                install: install,
                conversation: conversation,
                // The relay's store as well as the daemon's: from 1.10.0 a relayed
                // robot installs from the Hub's catalogue by name. A robot on loan to
                // a web app keeps the store it had, under the app's cover.
                isStoreAvailable: session.canBrowseApps || session.isLent,
                signIn: { router.showsAccount = true },
                findRobot: findRobot,
                showSettings: { router.tab = .settings }
            )
            .hfAccountToolbar(isPresented: $router.showsAccount)
        }
    }
}
