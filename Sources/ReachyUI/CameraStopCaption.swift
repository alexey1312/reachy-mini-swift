import Foundation
import ReachyDesign
import ReachyKit
import ReachyMedia

/// What a stopped camera says, and whether its Try again asks first.
///
/// **A stopped camera is a phase that offers Try again**: `.stalled` and
/// `.mediaDidNotStart`. The other phases keep their own status in `CameraViewport`, and
/// this answers nil for them.
///
/// **An app on the robot can release the robot's media and use the camera itself.**
/// The daemon then stops its media pipeline and reports `media_released`, and the
/// camera here stalls. Try again sends `POST /api/media/acquire`, which takes the
/// camera back from that app without a word to it. So while the media is released, the
/// caption says that the camera is in use, and Try again asks first (`confirmation`).
/// It names the app when the robot session knows one. It asks with no app known too:
/// the app poll can be 15 s behind an app that started a moment ago, and a program
/// that is not an app can release the media as well.
///
/// **A camera that did not start promises nothing.** In `.mediaDidNotStart` no probe
/// follows, so the video does not come back by itself when the app gives the media
/// back. Its caption says what the robot said, and Try again still asks.
///
/// **Over the relay the gave-up caption names the app that was running** when the
/// session ended, if the robot session knows one. The relay acquires nothing, so that
/// Try again does not ask.
///
/// Pure, because two of its answers cannot be captured: a reference shows one state of
/// the caption, and a `confirmationDialog` captures as nothing. `CameraStopCaptionTests`
/// holds the choice for each combination and the copy of the dialog.
enum CameraStopCaption: Equatable {
    /// On the LAN, as it always read: both attempts stalled, and the session probes.
    case stalled
    /// Over the relay, a probe is still to come.
    case reconnecting
    /// Over the relay, the probes are spent. `app` is the app that was running on the
    /// robot when the session ended, if the robot session knows one.
    case gaveUp(app: String?)
    /// The robot said that its media pipeline did not start (daemon 1.15.0).
    case mediaDidNotStart
    /// The robot's media is released for direct access. `app` is the app that holds the
    /// robot, if the robot session knows one. Try again takes the media back from it, so
    /// Try again asks first.
    case appHoldsMedia(app: String?)
    /// The robot said that its media pipeline did not start, and its media is released
    /// for direct access. No probe follows, so nothing promises the video back. Try again
    /// asks first, as for `appHoldsMedia`.
    case heldMediaDidNotStart(app: String?)

    /// Nil where the phase offers no Try again: `.connecting`, `.waitingForProducer`,
    /// `.streaming` and `.failed`.
    ///
    /// Released media comes first, because it is the one cause the robot names. Only a
    /// LAN status carries `media_released`, so over the relay the recovery decides.
    init?(phase: CameraSession.Phase, recovery: CameraSession.Recovery?, robot: CameraRobotFacts) {
        guard phase == .stalled || phase == .mediaDidNotStart else { return nil }
        if robot.mediaReleased {
            self = phase == .mediaDidNotStart
                ? .heldMediaDidNotStart(app: robot.runningApp)
                : .appHoldsMedia(app: robot.runningApp)
        } else if phase == .mediaDidNotStart {
            self = .mediaDidNotStart
        } else {
            switch recovery {
            case nil: self = .stalled
            case .reconnecting: self = .reconnecting
            case .gaveUp: self = .gaveUp(app: robot.runningApp)
            }
        }
    }

    /// The dialog Try again shows before it takes the media back from an app. Nil where
    /// Try again does not ask.
    var confirmation: Confirmation? {
        switch self {
        case .appHoldsMedia, .heldMediaDidNotStart: Self.takeBack
        case .stalled, .reconnecting, .gaveUp, .mediaDidNotStart: nil
        }
    }

    var asksBeforeRetry: Bool {
        confirmation != nil
    }

    /// **The dialog does not name the app.** The caption behind it does, on a line of
    /// its own, so this sentence holds no runtime text and stays in the catalogue.
    static let takeBack = Confirmation(
        title: .reachy("Take the camera back from the app?"),
        message: .reachy(
            // swiftlint:disable:next line_length
            "The app on the robot uses the camera and the audio now. If you take them back, the app can stop working."
        ),
        confirm: .reachy("Take the camera back")
    )

    var title: LocalizedStringResource {
        switch self {
        case .stalled, .gaveUp: .reachy("Camera unavailable")
        case .reconnecting: .reachy("Reconnecting…")
        case .mediaDidNotStart, .heldMediaDidNotStart: .reachy("Camera did not start")
        case .appHoldsMedia: .reachy("Camera in use")
        }
    }

    var symbol: String {
        self == .reconnecting ? "video.badge.ellipsis" : "video.slash"
    }

    /// The app's title, which the caption shows on a line of its own above `detail`.
    /// It is runtime text, so it stays out of every sentence.
    var app: String? {
        switch self {
        case let .gaveUp(app): app
        case let .appHoldsMedia(app), let .heldMediaDidNotStart(app): app
        case .stalled, .reconnecting, .mediaDidNotStart: nil
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .stalled:
            .reachy("The video connection did not finish setting up, even on a second try.")
        case .reconnecting:
            .reachy("The video connection does not work now. The app tries again a few times.")
        case .gaveUp(app: nil):
            .reachy(
                // swiftlint:disable:next line_length
                "The video connection did not come back after several tries. Switch the robot off and then on. Then try again."
            )
        case .gaveUp:
            .reachy(
                // swiftlint:disable:next line_length
                "This app was running on the robot when the video stopped, and it can hold the camera. Switch the robot off and then on. Then try again."
            )
        case .mediaDidNotStart, .heldMediaDidNotStart:
            // The robot said so at once (daemon 1.15.0), and what frees the camera is on
            // the robot, so the retry is the reader's to ask for here too.
            .reachy(
                // swiftlint:disable:next line_length
                "The robot could not start its camera. Another program on the robot may be using it. Stop that program, then try again."
            )
        case .appHoldsMedia(app: nil):
            .reachy(
                // swiftlint:disable:next line_length
                "A program on the robot uses the camera and the audio directly. The video comes back when the program gives them back."
            )
        case .appHoldsMedia:
            .reachy(
                // swiftlint:disable:next line_length
                "This app on the robot uses the camera and the audio directly. The video comes back when the app gives them back."
            )
        }
    }
}

/// What the robot session knows that bears on a stopped camera.
struct CameraRobotFacts: Equatable {
    /// `media_released` in the robot's last status: an app released the robot's camera
    /// and audio for direct access. Only a LAN status carries the field.
    var mediaReleased = false
    /// The title of the app that holds the robot at the last reading. Over the relay a
    /// reading that failed leaves the one before it, so this is the app that was running
    /// when the session ended.
    var runningApp: String?

    /// No robot session: the first run, and a preview that hands in none.
    static let unknown = CameraRobotFacts()

    init(mediaReleased: Bool = false, runningApp: String? = nil) {
        self.mediaReleased = mediaReleased
        self.runningApp = runningApp
    }

    /// An app that has finished or crashed does not hold the robot. An unfamiliar state
    /// does, as `RobotAppStatus.State.isBusy` reads it.
    @MainActor
    init(session: RobotSession) {
        mediaReleased = session.lastStatus?.mediaReleased == true
        runningApp = session.runningApp.flatMap { $0.isBusy ? $0.app.title : nil }
    }
}
