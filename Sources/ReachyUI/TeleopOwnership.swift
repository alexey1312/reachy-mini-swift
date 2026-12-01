import ReachyDesign
import ReachyKit
import ReachyTeleop
import SwiftUI

/// Who drives the head from one teleop surface: the reader, or an app on the robot.
///
/// An app that holds the robot owns its head, so a surface asks before it takes the
/// robot away (`Stop <app>?`). Confirm stops the app and waits until the daemon lets
/// go (`RobotSession.takeRobotFromApp`); Cancel leaves the surface inert with a caption
/// naming the app, and the surface asks again only for another app. Each surface owns
/// one, because the answer belongs to the screen it was given on.
///
/// The copy lives here, as `Confirmation` asks, because a dialog captures as nothing.
@MainActor
@Observable
final class TeleopOwnership {
    /// The session, and the name of the app the dialog asked about.
    typealias TakeOver = @MainActor (RobotSession, String) async throws -> Void

    /// The app the dialog asks about while it is up.
    private(set) var asking: RobotApp?
    /// The app the reader chose to leave running, by name.
    private(set) var declined: String?
    private(set) var isTakingOver = false
    /// Why the app did not stop, in the daemon's words. Shown while the app still holds
    /// the robot, which it does when the stop failed.
    private(set) var failure: String?

    private let takeOver: TakeOver

    init(takeOver: @escaping TakeOver = { try await $0.takeRobotFromApp(named: $1) }) {
        self.takeOver = takeOver
    }

    /// The app that holds the robot now, or nil. An unfamiliar state counts as held,
    /// the way `RobotAppStatus.State.isBusy` reads it.
    static func app(holding session: RobotSession) -> RobotApp? {
        guard let status = session.runningApp, status.isBusy else { return nil }
        return status.app
    }

    /// The dialog's three lines. The title names the app, as `RobotPowerOffModel` names
    /// it, by `title`; the confirm button reuses the dock's "Stop the app".
    static func confirmation(forAppTitled title: String) -> Confirmation {
        Confirmation(
            title: .reachy("Stop \(title)?"),
            message: .reachy("The app controls the robot. Stop it to drive the robot from here."),
            confirm: .reachy("Stop the app")
        )
    }

    /// Whether a touch may drive now. While an app holds the robot the touch asks
    /// instead, and is not applied: the pad's first deflection is the question.
    func mayDrive(_ session: RobotSession?) -> Bool {
        guard let session, let app = Self.app(holding: session) else { return true }
        if !isTakingOver, declined != app.name {
            ask(about: app)
        }
        return false
    }

    /// Asks about the app that holds the robot, if one does. The Controller screen asks
    /// as it opens, and again from its caption after a Cancel.
    func ask(_ session: RobotSession) {
        guard !isTakingOver, let app = Self.app(holding: session) else { return }
        ask(about: app)
    }

    /// Cancel, or the dialog dismissed: the app keeps the robot.
    func decline() {
        if let asking {
            declined = asking.name
        }
        asking = nil
    }

    /// Confirm. Takes the app the dialog was built for rather than reading `asking`,
    /// because SwiftUI may dismiss the dialog — which declines — before or after it
    /// runs the button's action. Answers the task, which a test awaits.
    @discardableResult
    func confirm(_ app: RobotApp, session: RobotSession) -> Task<Void, Never> {
        asking = nil
        declined = nil
        failure = nil
        isTakingOver = true
        return Task {
            defer { isTakingOver = false }
            do {
                try await takeOver(session, app.name)
            } catch {
                failure = RobotSession.message(for: error)
                declined = app.name
            }
        }
    }

    /// The one short line that says why this surface does not drive, or nil while it
    /// may.
    ///
    /// `namesUndecidedApp` is the Controller screen's: it asks as it opens, so it is
    /// inert under the question as well as after a Cancel. The pad over the picture
    /// names an app only after a Cancel, because a touch there is what asks.
    ///
    /// A `String` rather than a resource, because the slot also carries the daemon's
    /// own words for a stop that failed (project rule 9).
    func caption(_ session: RobotSession, namesUndecidedApp: Bool) -> String? {
        if let hold = session.teleopHold {
            return String(localized: hold.caption)
        }
        if isTakingOver {
            return String(localized: .reachy("Stopping…"))
        }
        guard let app = Self.app(holding: session) else { return nil }
        // Only for the app whose stop failed. Another app that replaced it is still
        // undecided, and a caption here would disable the touch that asks about it.
        if declined == app.name, let failure {
            return failure
        }
        guard namesUndecidedApp || declined == app.name else { return nil }
        return String(localized: .reachy("\(app.title) is using the robot."))
    }

    /// Whether the surface drives freely: the session's gate is open and no app holds
    /// the robot. What the game controller and the headphones follow, and what turning
    /// true re-adopts the robot's pose on (`TeleopDriver.readopt()`).
    static func drivesFreely(_ session: RobotSession) -> Bool {
        session.isAwake && session.teleopMayDrive && app(holding: session) == nil
    }

    private func ask(about app: RobotApp) {
        failure = nil
        asking = app
    }
}

extension View {
    /// The `Stop <app>?` dialog for one surface. `session` is nil where the surface
    /// sees none, and then nothing asks.
    func teleopTakeOverDialog(_ ownership: TeleopOwnership, session: RobotSession?) -> some View {
        let confirmation = TeleopOwnership.confirmation(forAppTitled: ownership.asking?.title ?? "")
        return confirmationDialog(
            confirmation.title,
            isPresented: Binding(get: { ownership.asking != nil }, set: {
                if !$0 {
                    ownership.decline()
                }
            }),
            titleVisibility: .visible
        ) {
            if let app = ownership.asking, let session {
                Button(confirmation.confirm, role: .destructive) {
                    ownership.confirm(app, session: session)
                }
                Button(.reachy("Cancel"), role: .cancel) {
                    ownership.decline()
                }
            }
        } message: {
            Text(confirmation.message)
        }
    }
}

private struct TeleopSessionKey: EnvironmentKey {
    static let defaultValue: RobotSession? = nil
}

extension EnvironmentValues {
    /// The robot a surface that sees no session of its own drives — the pad over the
    /// picture. `ViewportView` sets it beside `\.headTrackingMayDrive`; anywhere else,
    /// a preview included, it is nil, and the pad drives as it did before it had one:
    /// from neutral, never standing down, and parking nothing.
    ///
    /// The session rather than a `teleopMayDrive` flag beside `\.headTrackingMayDrive`,
    /// because the pad asks it four questions — may it drive and why not, from where,
    /// who holds the robot, and whether to park on the way out — and a flag published
    /// beside the session would be a second answer to the first one.
    var teleopSession: RobotSession? {
        get { self[TeleopSessionKey.self] }
        set { self[TeleopSessionKey.self] = newValue }
    }
}
