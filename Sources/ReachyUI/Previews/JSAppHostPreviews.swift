import ReachyKit
@testable import ReachyUI
import SwiftUI

// Every phase of a hosted JS app around its page (ADR 0006). The page itself is a
// `WKWebView`, which renders nothing headless and is not mounted under
// `reachyPreviewMode`, so these hold the bar with its Close button, the caption
// over the empty page, and the failure.
//
// `.live` is deliberately absent. The page is the whole of it, so it is
// uncapturable in the sense `AppSettingsScreen.ready` is. `.left` is absent too: it
// lasts until the cover goes.
//
// Each caption has a spinner beside it, and an indeterminate `ProgressView` captures
// at whatever phase it reached (`Sources/ReachyUI/AGENTS.md`).
#if DEBUG
    #Preview("Web app — loading") {
        PreviewScene.jsAppHost(.loading)
    }

    #Preview("Web app — reaching the robot") {
        PreviewScene.jsAppHost(.connecting(.link))
    }

    #Preview("Web app — opening a session") {
        PreviewScene.jsAppHost(.connecting(.session))
    }

    #Preview("Web app — waking the robot") {
        PreviewScene.jsAppHost(.connecting(.wake))
    }

    // The SDK may report `connecting` with no step at all.
    #Preview("Web app — connecting") {
        PreviewScene.jsAppHost(.connecting(nil))
    }

    // Close is disabled here: the page is putting the robot to sleep.
    #Preview("Web app — putting the robot to sleep") {
        PreviewScene.jsAppHost(.leaving)
    }

    // The reason is the page's own runtime text — here what the Hello World Space
    // answered on 2026-10-01 to a token the Hub refused.
    #Preview("Web app — stopped") {
        PreviewScene.jsAppHost(.failed("Error: HTTP 401"))
    }
#endif
