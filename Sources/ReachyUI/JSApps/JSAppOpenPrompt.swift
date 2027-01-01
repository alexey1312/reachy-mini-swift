import Foundation
import ReachyDesign
import ReachyKit

extension JSAppVisit.Check {
    /// What an open has to settle first, from a reading of the robot taken at the tap
    /// (`RobotSession.appForHandover()`).
    ///
    /// **Two sources of commands.** A web app drives the robot itself, through a
    /// session of its own on central. A Python app that holds the robot goes on
    /// driving it: central admits the page beside it as a control-only session, and
    /// the app keeps the slot (ADR 0006, decision 3). Nothing on the robot puts the
    /// two in order, so the host asks before it opens a page over a running app.
    ///
    /// An unfamiliar process state counts as holding the robot, the way
    /// `RobotAppStatus.State.isBusy` treats it. An app that finished or crashed holds
    /// nothing. The daemon refuses a second stop with 400, so an app that already
    /// stops is waited for and nobody is asked.
    init(runningApp status: RobotAppStatus?, isRelayed: Bool) {
        guard let status, status.isBusy else {
            self = .free(isRelayed: isRelayed)
            return
        }
        self = status.state == .stopping
            ? .stopping
            : .running(JSAppVisit.Running(name: status.app.name, title: status.app.title))
    }
}

/// The words of the question before an open.
///
/// A `confirmationDialog` captures as nothing headless, so its copy is built here,
/// where a test reads it (`Sources/ReachyUI/AGENTS.md`, the power-off dialog's
/// finding).
struct JSAppOpenPrompt: Equatable {
    /// The app that holds the robot.
    let running: JSAppVisit.Running

    var title: String {
        String(localized: .reachy("Stop the app on the robot?"))
    }

    /// The app's name stands on a line of its own. A sentence or a button with the
    /// name inside is a key with a placeholder, and the catalogue holds none of those
    /// (`Sources/ReachyDesign/AGENTS.md`), so it would stay English in every language.
    var message: String {
        let reason = String(localized: .reachy(
            // swiftlint:disable:next line_length
            "A web app drives the robot itself. If the app on the robot continues to run, the two apps send commands to the motors at the same time."
        ))
        return "\(running.title)\n\n\(reason)"
    }

    var confirm: String {
        String(localized: .reachy("Stop it and open"))
    }
}

/// Why an open failed, for the alert over the list and for the cover.
struct JSAppFailureText: Equatable {
    let failure: JSAppVisit.Failure
    /// The app was on screen before it failed.
    var wasLive = false

    static let openTitle: LocalizedStringResource = .reachy("The web app did not open")

    var title: LocalizedStringResource {
        wasLive ? .reachy("The web app stopped") : Self.openTitle
    }

    var message: String {
        switch failure {
        case .timedOut:
            String(localized: .reachy("Reachy did not answer through Hugging Face in time."))
        case .robotBusy:
            String(localized: .reachy("Something else holds Reachy through Hugging Face."))
        case .page:
            String(localized: .reachy("The app reported an error and stopped."))
        case let .message(message):
            message
        }
    }

    /// The page's own words, in whatever language its author wrote them. They go
    /// behind Show details, because they are for a report and not for the reader.
    var details: String? {
        if case let .page(details) = failure, !details.isEmpty {
            details
        } else {
            nil
        }
    }
}
