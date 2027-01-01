import ReachyKit
@testable import ReachyUI
import SwiftUI

// The Web apps section of the Apps tab (ADR 0006), in every state a reader lands in.
// Each preview hands the screen a parked model, so nothing is fetched.
#Preview("Web apps — listed") {
    PreviewScene.jsApps(.preview())
}

// In front of everything, the sign-in's description included.
#Preview("Web apps — notice") {
    PreviewScene.jsApps(.preview(moderation: AppModeration.preview(noticeAccepted: false)))
}

#Preview("Web apps — no account") {
    PreviewScene.jsApps(.preview(access: .init(account: .signedOut, robotLink: .unknown, remoteAccess: .offline)))
}

#Preview("Web apps — robot not linked") {
    PreviewScene.jsApps(.preview(access: .init(robotLink: .notLinked, remoteAccess: .offline)))
}

#Preview("Web apps — robot offline on Hugging Face") {
    PreviewScene.jsApps(.preview(access: .init(remoteAccess: .offline)))
}

// A wired unit or a simulator: nothing to do about it, so the card has no button.
#Preview("Web apps — no remote access") {
    PreviewScene.jsApps(.preview(access: .init(robotLink: .unknown, remoteAccess: .unavailable)))
}

// An open is under way, before the cover is up: its row turns and the others wait.
#Preview("Web apps — opening") {
    PreviewScene.jsApps(.preview(), visit: .preview(.checking))
}

#Preview("Web apps — loading") {
    PreviewScene.jsApps(.preview(apps: [], isLoading: true))
}

#Preview("Web apps — catalogue failed") {
    PreviewScene.jsApps(.preview(apps: [], lastError: "The web app catalogue answered HTTP 503"))
}

// `someone` wrote Puppet, so it leaves the list and the hidden authors' row says why.
#Preview("Web apps — an author hidden") {
    PreviewScene.jsApps(.preview(moderation: AppModeration.preview(hiddenAuthors: ["someone"])))
}

// A relayed robot too old for a store still opens web apps.
#Preview("Web apps — store needs the local network") {
    PreviewScene.jsApps(.preview(), section: .discover, isStoreAvailable: false)
}

#Preview("Web app page") {
    PreviewScene.jsAppDetail(.previewHelloWorld)
}

#Preview("Web app page — step left") {
    PreviewScene.jsAppDetail(.previewTelepresence, model: .preview(access: .init(account: .signedOut)))
}

// Its card asks for more than a sign-in, so it opens on Hugging Face and not here.
#Preview("Web app page — asks for more access") {
    PreviewScene.jsAppDetail(.previewPuppet)
}
