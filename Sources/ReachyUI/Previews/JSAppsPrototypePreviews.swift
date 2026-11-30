import ReachyKit
@testable import ReachyUI
import SwiftUI

// The #159 prototype's list, Settings → Advanced → Web apps (ADR 0006), in every
// state a reader lands in. Each preview hands the screen a parked model, so nothing
// is fetched and nobody signs in.
//
// Not covered: the sign-in sheet, which is `ASWebAuthenticationSession`'s own, and
// the row's menu with Report and Hide, which is a context menu. The menu's wiring is
// asserted in `JSAppsModerationTests` instead.
#if DEBUG
    // The web apps' notice, in front of everything: the sign-in as well as the apps.
    #Preview("Web apps — notice") {
        PreviewScene.jsAppsPrototype(.preview(moderation: AppModeration.preview(noticeAccepted: false)))
    }

    #Preview("Web apps — signed out") {
        PreviewScene.jsAppsPrototype(.preview(signedInAs: nil, robot: .unknown))
    }

    #Preview("Web apps — sign-in failed") {
        PreviewScene.jsAppsPrototype(
            .preview(signedInAs: nil, robot: .unknown, authorizationError: "Hugging Face refused the sign-in.")
        )
    }

    #Preview("Web apps — asking central") {
        PreviewScene.jsAppsPrototype(.preview(robot: .resolving))
    }

    // Signed in, the robot found on central, and the catalogue listed: an official
    // app with a server, a static one, and one that asks for more than a sign-in.
    #Preview("Web apps — listed") {
        PreviewScene.jsAppsPrototype(.preview())
    }

    #Preview("Web apps — robot held by an app") {
        PreviewScene.jsAppsPrototype(.preview(robot: .found(.preview(isBusy: true, activeApp: "telepresence"))))
    }

    // What a simulated daemon gives: it registers on central with no hardware id.
    #Preview("Web apps — robot not listed") {
        PreviewScene.jsAppsPrototype(.preview(robot: .notListed(count: 1)))
    }

    #Preview("Web apps — central failed") {
        PreviewScene.jsAppsPrototype(.preview(robot: .failed("The request timed out.")))
    }

    #Preview("Web apps — catalogue loading") {
        PreviewScene.jsAppsPrototype(.preview(apps: [], isLoadingCatalogue: true))
    }

    #Preview("Web apps — catalogue failed") {
        PreviewScene.jsAppsPrototype(.preview(apps: [], catalogueError: "The web app catalogue answered HTTP 503"))
    }

    // `someone` wrote Puppet, so it leaves the list and the hidden authors' row
    // says why.
    #Preview("Web apps — an author hidden") {
        PreviewScene.jsAppsPrototype(.preview(moderation: AppModeration.preview(hiddenAuthors: ["someone"])))
    }

    #Preview("Web apps — hidden authors") {
        PreviewScene.jsAppsHiddenAuthors(AppModeration.preview(hiddenAuthors: ["someone"]))
    }
#endif
