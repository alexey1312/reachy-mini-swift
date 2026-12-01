import ReachyKit
@testable import ReachyUI
import SwiftUI

// The #159 prototype is `DEBUG` only (ADR 0006), and so are its previews. The
// snapshot target and the storybook build Debug, so both still compile them.
#if DEBUG
    /// Preview wrappers for the hosted JS apps: the full-screen host and the
    /// prototype's list.
    ///
    /// Not `private`, like every other factory: Prefire copies each preview body into
    /// a generated file, where a `private` helper is out of scope.
    @MainActor
    extension PreviewScene {
        /// The host around a page that is not there. Under `reachyPreviewMode` the
        /// web view is not even mounted, so what a capture holds is the bar, the
        /// caption over the empty page, and the failure.
        static func jsAppHost(_ phase: JSAppHostModel.Phase) -> some View {
            JSAppHostScreen(model: .preview(phase)) {}
                .preview()
        }

        /// The prototype's list, with an opener that does nothing. Without one every
        /// row draws disabled, which is a state no running app reaches: the root
        /// always mounts the host.
        static func jsAppsPrototype(_ model: JSAppsPrototypeModel, session: RobotSession? = nil) -> some View {
            let session = session ?? .preview()
            return NavigationHost {
                JSAppsPrototypeScreen(session: session, model: model)
            }
            .environment(\.reachyOpenJSApp, JSAppOpener { _, _ in })
            .preview()
        }

        /// The hidden authors' list as the web apps open it, with the footer that
        /// names both catalogues.
        static func jsAppsHiddenAuthors(_ moderation: AppModeration) -> some View {
            NavigationHost {
                HiddenAuthorsScreen(moderation: moderation, footer: JSAppsPrototypeScreen.hiddenAuthorsFooter) {}
            }
            .preview()
        }
    }
#endif
