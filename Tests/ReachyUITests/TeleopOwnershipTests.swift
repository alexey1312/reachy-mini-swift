import Foundation
import ReachyDesign
import ReachyKit
@testable import ReachyUI
import Testing

/// Asking before taking the robot from an app, and the one line a surface shows while
/// it stands down. The dialog captures as nothing, so its words are asserted here.
@MainActor
@Suite("Teleop ownership", .timeLimit(.minutes(1)))
struct TeleopOwnershipTests {
    private struct Refused: Error, LocalizedError {
        var errorDescription: String? {
            "No app is currently running"
        }
    }

    private var app: RobotApp {
        RobotApp.previewInstalled[0]
    }

    private func running() -> RobotSession {
        RobotSession.preview(runningApp: .preview(.running))
    }

    @Test("the dialog names the app, says why, and stops it")
    func confirmationCopy() {
        let confirmation = TeleopOwnership.confirmation(forAppTitled: "Dance")

        #expect(String(localized: confirmation.title) == "Stop Dance?")
        #expect(String(localized: confirmation.message) == String(localized: .reachy(
            "The app controls the robot. Stop it to drive the robot from here."
        )))
        #expect(String(localized: confirmation.confirm) == String(localized: .reachy("Stop the app")))
    }

    @Test("with no app on the robot a touch drives and nothing asks")
    func noAppDrives() {
        let ownership = TeleopOwnership()

        #expect(ownership.mayDrive(.preview()))
        #expect(ownership.mayDrive(nil))
        #expect(ownership.asking == nil)
    }

    /// The first touch is the question, and a reader who said no is not asked again on
    /// every touch after it.
    @Test("a touch over an app asks once, and Cancel leaves the pad inert")
    func cancelLeavesThePadInert() {
        let ownership = TeleopOwnership()
        let session = running()

        #expect(ownership.mayDrive(session) == false)
        #expect(ownership.asking?.name == app.name)
        ownership.decline()

        #expect(ownership.asking == nil)
        #expect(ownership.mayDrive(session) == false)
        #expect(ownership.asking == nil)
        #expect(ownership.caption(session, namesUndecidedApp: false) == "\(app.title) is using the robot.")
    }

    @Test("Confirm stops the app through the session and clears the answer")
    func confirmTakesTheRobot() async {
        let stops = Counter()
        let ownership = TeleopOwnership { _, _ in stops.value += 1 }
        let session = running()
        _ = ownership.mayDrive(session)

        let takeOver = ownership.confirm(app, session: session)
        #expect(ownership.isTakingOver)
        #expect(ownership.caption(session, namesUndecidedApp: false) == String(localized: .reachy("Stopping…")))
        await takeOver.value

        #expect(stops.value == 1)
        #expect(ownership.isTakingOver == false)
        #expect(ownership.declined == nil)
        #expect(ownership.asking == nil)
    }

    /// SwiftUI may dismiss the dialog, which declines, before it runs the button's
    /// action; the confirm must still win.
    @Test("Confirm wins over the dismissal that declined just before it")
    func confirmAfterTheDismissal() async {
        let ownership = TeleopOwnership { _, _ in }
        let session = running()
        _ = ownership.mayDrive(session)

        ownership.decline()
        await ownership.confirm(app, session: session).value

        #expect(ownership.declined == nil)
    }

    @Test("a stop that failed is shown in the daemon's words, and the pad stays inert")
    func aFailedStopIsShown() async {
        let ownership = TeleopOwnership { _, _ in throw Refused() }
        let session = running()
        _ = ownership.mayDrive(session)

        await ownership.confirm(app, session: session).value

        #expect(ownership.caption(session, namesUndecidedApp: false) == "No app is currently running")
        #expect(ownership.mayDrive(session) == false)
    }

    @Test("A failed stop leaves the pad available to ask about a different app")
    func replacementCanBeConfirmed() async {
        let ownership = TeleopOwnership { _, _ in throw Refused() }
        await ownership.confirm(app, session: running()).value
        let other = RobotApp.preview(name: "other")
        let session = RobotSession.preview(runningApp: .init(app: other, state: .running))

        #expect(ownership.caption(session, namesUndecidedApp: false) == nil)
        #expect(!ownership.mayDrive(session))
        #expect(ownership.asking?.name == other.name)
    }

    /// The Controller screen asks as it opens, so it is inert under the question too;
    /// the pad over the picture names the app only after a Cancel.
    @Test("the Controller screen names an app it has not asked about yet; the pad does not")
    func undecidedCaption() {
        let ownership = TeleopOwnership()
        let session = running()

        #expect(ownership.caption(session, namesUndecidedApp: true) == "\(app.title) is using the robot.")
        #expect(ownership.caption(session, namesUndecidedApp: false) == nil)
    }

    @Test("a move or a power change says so before anything about an app")
    func holdCaptionComesFirst() {
        let ownership = TeleopOwnership()
        let moving = RobotSession.preview(
            moveActivity: .playing(.preview(move: "dance")),
            runningApp: .preview(.running)
        )
        let parking = RobotSession.preview(moveActivity: .recentring(uuid: nil))
        let waking = RobotSession.preview(powerTransition: .wakingUp)

        #expect(ownership.caption(moving, namesUndecidedApp: true) == String(localized: .reachy(
            "A move is running on the robot"
        )))
        #expect(
            ownership.caption(parking, namesUndecidedApp: true) == String(localized: .reachy("Returning to neutral…"))
        )
        #expect(ownership.caption(waking, namesUndecidedApp: true) == String(localized: .reachy("Waking up…")))
        #expect(ownership.caption(.preview(), namesUndecidedApp: true) == nil)
    }

    /// What the controls, the game controller and the headphones follow, and what
    /// re-adopts the pose when it turns true.
    @Test("a surface drives freely only awake, with no move, no power change and no app")
    func drivesFreely() {
        #expect(TeleopOwnership.drivesFreely(.preview()))
        #expect(TeleopOwnership.drivesFreely(running()) == false)
        #expect(TeleopOwnership.drivesFreely(.preview(status: .preview(motorMode: .disabled))) == false)
        #expect(TeleopOwnership.drivesFreely(.preview(moveActivity: .stopping(.preview(move: "dance")))) == false)
        #expect(TeleopOwnership.drivesFreely(.preview(powerTransition: .goingToSleep)) == false)
        // An app that ended no longer holds the robot.
        #expect(TeleopOwnership.drivesFreely(.preview(runningApp: .previewCrashed)))
    }
}

@MainActor
private final class Counter {
    var value = 0
}
