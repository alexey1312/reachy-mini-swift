import ReachyKit
import ReachyMedia
import ReachyTeleop
@testable import ReachyUI
import SwiftUI

// The video layer is a Metal-backed `RTCMTLVideoView` and captures as an empty rectangle, so the
// phases that draw an overlay carry this screen's cover — `.stalled` once per caption.
// `.streaming` is here anyway, twice: its chrome is not the video and does render, and the
// return-to-neutral button is conditional — a reference for the turned state alone could not tell
// it apart from a permanent one. Expect a black frame with controls on it, which is exactly what
// is under test.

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

// Over the relay a stalled camera probes a few times, then gives up and asks for the robot to
// be switched off and on. Only a relay session reaches either, so the recovery is handed in.
#Preview("Camera — reconnecting") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.stalled, recovery: .reconnecting))
    }
}

#Preview("Camera — gave up") {
    PreviewScene.pane {
        CameraViewport(session: .preview(.stalled, recovery: .gaveUp))
    }
}

// The same give-up, from a relay session whose last reading named a running app. The caption
// names it on a line of its own.
#Preview("Camera — gave up, an app ran") {
    PreviewScene.pane {
        CameraViewport(
            session: .preview(.stalled, recovery: .gaveUp),
            robot: .preview(address: nil, link: .remote, runningApp: .previewConversation)
        )
    }
}

// On the LAN an app released the robot's media to use the camera itself. The caption names the
// app, and Try again asks before it takes the camera back. The dialog captures as nothing, so
// `CameraStopCaptionTests` holds its copy.
#Preview("Camera — app holds the media") {
    PreviewScene.pane {
        CameraViewport(
            session: .preview(.stalled),
            robot: .preview(status: .preview(mediaReleased: true), runningApp: .previewConversation)
        )
    }
}

// The media is released and the session knows no app: the app poll is behind, or a program
// that is not an app holds the camera. The caption names no app, and Try again still asks.
#Preview("Camera — in use, no app known") {
    PreviewScene.pane {
        CameraViewport(
            session: .preview(.stalled),
            robot: .preview(status: .preview(mediaReleased: true))
        )
    }
}

// The camera did not start while an app holds the released media. No probe follows, so the
// caption keeps the robot's sentence, names the app, and promises no video.
#Preview("Camera — did not start, an app holds the media") {
    PreviewScene.pane {
        CameraViewport(
            session: .preview(.mediaDidNotStart),
            robot: .preview(status: .preview(mediaReleased: true), runningApp: .previewConversation)
        )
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
