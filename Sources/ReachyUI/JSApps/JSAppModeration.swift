import Foundation
import ReachyKit

// The #159 prototype, which ships to nobody (ADR 0006).
#if DEBUG
    /// Report, hide and the notice for the web apps (ADR 0006, decision 4): the
    /// Python store's `AppModeration` and `AppModerationActions`, given the one
    /// thing that differs here, which is that a web app is never installed.
    ///
    /// The hidden authors are one list for both catalogues. An author is a Hub user
    /// name, and the person who wrote a web app is the same person as the author of
    /// their Python apps, so hiding them in one list hides them in the other.
    extension AppModeration {
        func isHidden(_ app: JSApp) -> Bool {
            isHidden(author: app.author)
        }

        /// Every web app with an author may be hidden. The Python store refuses an
        /// installed row, because hiding it would leave an app on the robot with no
        /// page to stop or remove it from. A web app is never on the robot, so
        /// hiding one leaves nothing behind.
        func canHideAuthor(of app: JSApp) -> Bool {
            app.author?.isEmpty == false
        }

        func hideAuthor(of app: JSApp) {
            guard canHideAuthor(of: app), let author = app.author else { return }
            hide(author: author)
        }
    }

    extension AppModerationActions {
        /// A web app, in its row's menu. Report is the Space's own report form
        /// (`JSApp.reportURL`), as for a Python app. Hide asks nothing, as in the
        /// store, and the row leaves the list at once.
        init(app: JSApp, moderation: AppModeration) {
            var hide: (@MainActor () -> Void)?
            if moderation.canHideAuthor(of: app) {
                hide = { moderation.hideAuthor(of: app) }
            }
            self.init(reportURL: app.reportURL, hide: hide)
        }
    }
#endif
