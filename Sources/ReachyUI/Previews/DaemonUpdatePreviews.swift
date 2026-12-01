import ReachyKit
@testable import ReachyUI
import SwiftUI

#Preview("Daemon update — available") {
    PreviewScene.daemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.2", minimum: "1.9.0", canSelfUpdate: true),
        state: .available(current: "1.8.2", latest: "1.9.1")
    )
}

#Preview("Daemon update — checking") {
    PreviewScene.daemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.2", minimum: "1.9.0", canSelfUpdate: true),
        state: .checking
    )
}

// The dead end: the robot is on the newest published release and it is still too old for this
// app. Nothing here can fix it, so the screen has to say so rather than offer a button.
#Preview("Daemon update — newest is still too old") {
    PreviewScene.daemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.2", minimum: "1.9.0", canSelfUpdate: true),
        state: .upToDate(current: "1.8.2")
    )
}

#Preview("Daemon update — robot offline") {
    PreviewScene.daemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.2", minimum: "1.9.0", canSelfUpdate: true),
        state: .robotOffline(current: "1.8.2")
    )
}

#Preview("Daemon update — finished") {
    PreviewScene.daemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.2", minimum: "1.9.0", canSelfUpdate: true),
        state: .finished(version: "1.9.1")
    )
}

// A Lite robot has no `/update/*` at all — the whole update section is replaced by an
// explanation pointing at the desktop app over USB.
#Preview("Daemon update — cannot self-update") {
    PreviewScene.daemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.2", minimum: "1.9.0", canSelfUpdate: false)
    )
}

// A Wireless reached over the relay updates itself with `start_update` from daemon 1.8.2.
// The pre-release switch is off, and the footer says why: the relay offers stable
// releases only.
#Preview("Daemon update — over the relay") {
    PreviewScene.relayDaemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.4", minimum: "1.9.0", canSelfUpdate: true),
        state: .available(current: "1.8.4", latest: "1.15.1")
    )
}

// A Wireless over the relay below 1.8.2 has no `start_update`. Only a reflash brings it up
// to date, so the footer names the Reachy Mini Flasher and links to its page.
#Preview("Daemon update — needs the Flasher") {
    PreviewScene.relayDaemonUpdate(
        DaemonUpdateRequirement(reported: "1.8.1", minimum: "1.9.0", canSelfUpdate: false, needsFlasher: true)
    )
}
