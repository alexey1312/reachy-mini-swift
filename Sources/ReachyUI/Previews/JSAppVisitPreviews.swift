import ReachyKit
@testable import ReachyUI
import SwiftUI

// A web app on the whole screen, in every phase around its page (ADR 0006).
//
// `.live` is deliberately absent. The page is the whole of it, and a `WKWebView`
// renders nothing headless. The question over a running app and the alert over the
// list are absent too: a dialog captures as nothing, and `JSAppOpenPromptTests` holds
// their words.
#Preview("Web app — letting go of the robot") {
    PreviewScene.jsAppVisit(.lending)
}

#Preview("Web app — loading") {
    PreviewScene.jsAppVisit(.open(.init(id: 1)))
}

#Preview("Web app — opening a session") {
    PreviewScene.jsAppVisit(.open(.init(id: 1, step: .session, mayHoldRobot: true)))
}

// On the robot's own network nothing is let go, so the first step is the page.
#Preview("Web app — waking the robot, same network") {
    PreviewScene.jsAppVisit(.open(.init(id: 1, step: .wake, mayHoldRobot: true)), isLent: false)
}

// Close is disabled here: the page is putting the robot to sleep.
#Preview("Web app — putting the robot to sleep") {
    PreviewScene.jsAppVisit(.leaving(page: 1, .closed))
}

#Preview("Web app — connecting again") {
    PreviewScene.jsAppVisit(.returning(.closed))
}

#Preview("Web app — did not open") {
    PreviewScene.jsAppVisit(.failed(.timedOut))
}

// The page's own words are behind Show details: here what the Hello World Space
// answered on 2026-10-01 to a token the Hub refused.
#Preview("Web app — stopped by the page") {
    PreviewScene.jsAppVisit(.failed(.page("Error: HTTP 401")))
}
