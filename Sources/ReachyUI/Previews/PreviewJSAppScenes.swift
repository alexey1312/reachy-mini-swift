import HuggingFaceAuth
import ReachyKit
@testable import ReachyUI
import SwiftUI

/// Preview wrappers for the web apps: their section of the Apps tab, an app's page,
/// and the cover.
///
/// Not `private`, like every other factory: Prefire copies each preview body into a
/// generated file, where a `private` helper is out of scope.
@MainActor
extension PreviewScene {
    static func jsApps(
        _ model: JSAppsModel,
        section: AppStoreModel.Section = .webApps,
        isStoreAvailable: Bool = true,
        visit: JSAppVisitHost? = nil
    ) -> some View {
        let session = RobotSession.preview(link: isStoreAvailable ? nil : .remote)
        return NavigationHost {
            AppStoreScreen(
                session: session,
                runningApp: .preview(),
                model: .preview(session: session, section: section, moderation: model.moderation),
                install: .preview(state: .idle, session: session),
                webApps: model,
                isStoreAvailable: isStoreAvailable
            )
        }
        .environment(visit ?? .preview())
        .preview()
    }

    static func jsAppDetail(_ app: JSApp, model: JSAppsModel? = nil) -> some View {
        NavigationHost {
            JSAppDetailSheet(app: app, model: model ?? .preview(), open: {}, dismiss: {})
        }
        .preview()
    }

    /// The cover around a page that is not there, so a capture holds the bar and the
    /// steps, or the failure.
    static func jsAppVisit(_ phase: JSAppVisit.Phase, isLent: Bool = true) -> some View {
        JSAppVisitScreen(host: .preview(phase, isLent: isLent))
            .preview()
    }
}
