import ReachyKit
import SwiftUI

/// Report and hide — the two things a reader can do about an app somebody else
/// wrote, on its page and in its row's menu.
///
/// One view for both hosts, for the pin button's reason: the menu and the page must
/// not drift into offering different things about the same app. Report opens the
/// Hub's own form in the browser, so Hugging Face's moderation receives it and this
/// app keeps nothing. Hide acts at once and asks nothing: it is undone from the
/// list Discover leads to (`HiddenAuthorsScreen`), and a confirmation would stand
/// between a reader and the one control guideline 1.2 asks to be easy.
///
/// **One view for both catalogues too.** A Python app and a web app are each a
/// Space with an `owner/name` id (`HubSpacePage`), so the two only differ in when
/// Hide is offered, and each initialiser decides that for its own catalogue. The
/// web apps' one is in `JSApps/JSAppModeration.swift`, behind `DEBUG` with the
/// rest of the prototype (ADR 0006).
struct AppModerationActions: View {
    /// Internal rather than private, so a test can check what each catalogue wires
    /// in without drawing a menu.
    let reportURL: URL?
    /// `nil` where Hide is not offered.
    let hide: (@MainActor () -> Void)?

    /// The glyph for a hidden author, here and on Discover's way back to them.
    static let hideSymbol = "eye.slash.circle"

    /// The parts each catalogue fills in.
    init(reportURL: URL?, hide: (@MainActor () -> Void)?) {
        self.reportURL = reportURL
        self.hide = hide
    }

    /// A Python app. The store rather than its `AppModeration` alone: whether Hide
    /// is offered depends on what the robot has installed
    /// (`AppStoreModel.canHideAuthor(of:)`). `afterHiding` is what the host does
    /// once the author is hidden — the page leaves, because it is the page of an app
    /// the reader has just asked not to see.
    ///
    /// An `if` rather than a ternary: the root `AGENTS.md` records a ternary that
    /// unifies an optional `@MainActor` closure with `nil` as failing with "failed
    /// to produce diagnostic for expression".
    init(app: RobotApp, store: AppStoreModel, afterHiding: @escaping () -> Void = {}) {
        var hide: (@MainActor () -> Void)?
        if store.canHideAuthor(of: app) {
            hide = {
                store.moderation.hideAuthor(of: app)
                afterHiding()
            }
        }
        self.init(reportURL: app.reportURL, hide: hide)
    }

    var body: some View {
        if let reportURL {
            Link(destination: reportURL) {
                Label(.reachy("Report this app"), systemImage: "flag")
            }
        }
        if let hide {
            Button(action: hide) {
                // `eye.slash` is half again as wide as its neighbours and stood 4.5 pt
                // past the icon column's leading edge. The circled form is within 2 pt
                // of the square and the flag above it, so the three make one column.
                Label(.reachy("Hide this author's apps"), systemImage: AppModerationActions.hideSymbol)
            }
        }
    }
}
