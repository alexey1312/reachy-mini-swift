import ReachyKit
@testable import ReachyUI
import SwiftUI

// What a reader sees before anything went wrong: the versions, the link, and a list
// that says it is empty rather than looking unfinished. Copy and Export are disabled.
#Preview("Diagnostics — empty") {
    PreviewScene.diagnostics(.preview())
}

// One of each kind, newest first, over the relay. The session ending carries the
// reason central gave, and the note stands for what the relay's recovery will write.
#Preview("Diagnostics — incidents") {
    PreviewScene.diagnostics(
        .preview([
            .init(.linkDegraded),
            .init(.linkRecovered),
            .init(.cameraRedial),
            .init(.cameraRecovered),
            .init(.cameraStalled),
            .init(.mediaDidNotStart),
            .init(.sessionEnded, detail: "Another session took over this robot."),
            .init(.note, detail: "The relay answered again after 4 s."),
        ]),
        session: .preview(address: nil, link: .remote, client: PreviewRemoteRobotClient())
    )
}
