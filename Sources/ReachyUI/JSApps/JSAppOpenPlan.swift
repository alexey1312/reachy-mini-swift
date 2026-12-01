import Foundation
import ReachyDesign
import ReachyKit

// The #159 prototype, which ships to nobody (ADR 0006).
#if DEBUG
    /// What opening a hosted JS app settles first, decided from the session's
    /// reading of the robot alone.
    ///
    /// **Two sources of commands.** A web app drives the robot itself, through a
    /// session of its own on central. A Python app that holds the robot goes on
    /// driving it: central admits the page beside it as a control-only session, and
    /// the app keeps the slot (ADR 0006, decision 3). Nothing on the robot puts the
    /// two in order, so both would send the motors commands at the same time. The
    /// host therefore asks before it opens a page over a running app, and stops the
    /// app first when the reader agrees.
    ///
    /// A value rather than a branch in `RootJSAppHost`, because the host is a view
    /// modifier no test can drive, and the question it asks is a `confirmationDialog`,
    /// which captures as nothing (`Sources/ReachyUI/AGENTS.md`).
    enum JSAppOpenPlan: Equatable {
        /// Nothing holds the robot: open at once.
        case open
        /// A Python app holds the robot. The reader decides: stop it and open, or
        /// cancel.
        case ask(running: RobotApp)
        /// An app is already stopping. Nobody has to decide to stop it, so the open
        /// waits for the daemon to let go and asks nothing. The daemon would also
        /// refuse a second stop with 400.
        case waitForRelease

        /// An unfamiliar process state counts as holding the robot, the way
        /// `RobotAppStatus.State.isBusy` treats it. An app that finished or crashed
        /// holds nothing: its process is gone, and so is the slot's lock.
        init(runningApp status: RobotAppStatus?) {
            guard let status, status.isBusy else {
                self = .open
                return
            }
            self = status.state == .stopping ? .waitForRelease : .ask(running: status.app)
        }

        /// How the stop before an open ended.
        enum Release: Equatable {
            case released
            /// The page stays shut, and the sentence says why.
            case failed(String)
            /// The call was abandoned and learned nothing, so nothing is said.
            case cancelled
        }

        /// Stops the app that holds the robot through `stop` — the session's
        /// `stopRunningAppAndWait(stopping:)` — and answers whether the page may open.
        ///
        /// **Only a slot seen clear opens the page.** A refused stop and a wait that
        /// ran out both leave the app driving the robot, which is the state the
        /// question exists to prevent, so the page stays shut and the reader is told.
        @MainActor
        static func release(_ stop: @MainActor () async throws -> Bool) async -> Release {
            do {
                return try await stop() ? .released : .failed(JSAppOpenPrompt.notReleased)
            } catch {
                guard let message = RobotSession.message(for: error) else { return .cancelled }
                return .failed(message)
            }
        }
    }

    /// The words of the question before an open, and of its failure.
    ///
    /// A `confirmationDialog` and an `alert` capture as nothing headless, so their
    /// copy is built here, where a test reads it (`Sources/ReachyUI/AGENTS.md`, the
    /// power-off dialog's finding). `String` rather than a resource for the reason
    /// `RobotPowerOffModel.confirmationMessage` gives: a test compares the words.
    struct JSAppOpenPrompt: Equatable {
        /// The app that holds the robot.
        let running: RobotApp

        var title: String {
            String(localized: .reachy("Stop the app on the robot?"))
        }

        var message: String {
            String(localized: .reachy(
                // swiftlint:disable:next line_length
                "A web app drives the robot itself. If the app on the robot continues to run, the two apps send commands to the motors at the same time."
            ))
        }

        /// The one line that names the app, so the only key that interpolates is
        /// the button, and the two sentences above stay in the catalogue.
        var confirm: String {
            String(localized: .reachy("Stop \(running.title) and open"))
        }

        /// The title of the alert when the page stays shut.
        static var failureTitle: String {
            String(localized: .reachy("The web app did not open"))
        }

        /// The app was asked to stop and was still named at the deadline.
        static var notReleased: String {
            String(localized: .reachy("The app on the robot did not stop in time."))
        }
    }
#endif
