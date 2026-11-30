import ReachyKit
import ReachyMedia
import ReachyTeleop
@testable import ReachyUI
import SwiftUI

// The video layer is a Metal-backed `RTCMTLVideoView` and captures as an empty rectangle, so the
// five phases that draw an overlay carry this screen's cover. `.streaming` is here anyway, twice:
// its chrome is not the video and does render, and the return-to-neutral button is conditional —
// a reference for the turned state alone could not tell it apart from a permanent one. Expect a
// black frame with controls on it, which is exactly what is under test.

#Preview("Camera — connecting") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.connecting))
    }
}

#Preview("Camera — waiting for producer") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.waitingForProducer))
    }
}

#Preview("Camera — unavailable") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.failed("The robot closed the signaling socket.")))
    }
}

#Preview("Camera — stalled") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.stalled))
    }
}

// Daemon 1.15.0 answers the acquire with 500 when its pipeline does not start.
#Preview("Camera — did not start") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.mediaDidNotStart))
    }
}

#Preview("Camera — facing forward") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.streaming), makeTeleop: PreviewScene.teleopFactory)
    }
}

#Preview("Camera — body turned") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.streaming))
            .overlay(alignment: .bottomTrailing) {
                TeleopPadCluster(
                    isVisible: true,
                    makeTeleop: PreviewScene.teleopFactory,
                    // `yaw` follows `bodyYaw`: head yaw is world-frame, so a turned body with
                    // `yaw: 0` is a head left staring at the room rather than down its own torso.
                    driver: TeleopDriver(target: .init(yaw: 1.2, bodyYaw: 1.2))
                )
            }
    }
}

// Follow my head over the picture, which is where a followed head is worth the most. Absent above,
// where no preview hands the pad a hub, so these two are its presence: off, then on.
#Preview("Camera — head tracking offered") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.streaming))
            .overlay(alignment: .bottomTrailing) {
                TeleopPadCluster(
                    isVisible: true,
                    makeTeleop: PreviewScene.teleopFactory,
                    headphones: .preview(status: .off)
                )
            }
    }
}

#Preview("Camera — following a head") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.streaming))
            .overlay(alignment: .bottomTrailing) {
                TeleopPadCluster(
                    isVisible: true,
                    makeTeleop: PreviewScene.teleopFactory,
                    headphones: .preview(status: .following)
                )
            }
    }
}

// The pad stands down while a move plays: inert, with the reason above it. It reads the robot
// from the environment, as it does under `ViewportView`; every preview above hands it none.
#Preview("Camera — pad standing down") {
    let session = RobotSession.preview(moveActivity: .playing(.preview(move: "happy_dance")))
    PreviewScene.pane {
        CameraViewport(session: .preview(.streaming))
            .overlay(alignment: .bottomTrailing) {
                TeleopPadCluster(isVisible: true, makeTeleop: PreviewScene.teleopFactory)
                    .environment(\.teleopSession, session)
            }
    }
}
