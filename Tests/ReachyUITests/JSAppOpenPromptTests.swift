import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// What opening a web app settles first (ADR 0006): a Python app that holds the
/// robot would go on driving it beside the page, so the host asks, and stops the app
/// first when the reader agrees.
@Suite("JS app open prompt", .timeLimit(.minutes(1)))
struct JSAppOpenPromptTests {
    private func check(_ status: RobotAppStatus?) -> JSAppVisit.Check {
        JSAppVisit.Check(runningApp: status, isRelayed: true)
    }

    @Test("nothing holding the robot opens at once, and keeps the transport")
    func nothingHeldOpens() {
        #expect(check(nil) == .free(isRelayed: true))
        #expect(JSAppVisit.Check(runningApp: nil, isRelayed: false) == .free(isRelayed: false))
    }

    /// A finished or crashed app's process is gone, and so is its lock on the robot.
    /// Asking the reader to stop it would ask about nothing.
    @Test("an app that finished or crashed holds nothing")
    func endedAppOpens() {
        #expect(check(.preview(.done)) == .free(isRelayed: true))
        #expect(check(.previewCrashed) == .free(isRelayed: true))
    }

    /// An unfamiliar state counts as holding the robot, which is the safe way to be
    /// wrong, as `RobotAppStatus.State.isBusy` has it.
    @Test("an app that holds the robot is a question, naming the app", arguments: [
        RobotAppStatus.State.running, .starting, .unknown("paused"),
    ])
    func busyAppAsks(state: RobotAppStatus.State) {
        let app = RobotApp.previewConversation

        #expect(check(RobotAppStatus(app: app, state: state)) == .running(.init(name: app.name, title: app.title)))
    }

    /// The daemon refuses a second stop with 400, and nobody has to decide to stop an
    /// app that is already on its way out.
    @Test("an app already stopping is waited for, with no question")
    func stoppingWaits() {
        #expect(check(.preview(.stopping)) == .stopping)
    }

    /// A `confirmationDialog` captures as nothing headless, so this is the only cover
    /// its words have.
    @Test("the question names the app it would stop")
    func promptNamesTheApp() {
        let prompt = JSAppOpenPrompt(running: .init(name: "chess", title: "Chess Coach"))

        #expect(prompt.title == "Stop the app on the robot?")
        #expect(prompt.confirm == "Stop it and open")
        #expect(prompt.message.hasPrefix("Chess Coach\n"))
        #expect(prompt.message.contains("send commands to the motors at the same time"))
    }

    /// The page's text is written by its author, in any language and at any length.
    @Test("only the page's own words wait behind Show details")
    func detailsAreThePagesWords() {
        #expect(JSAppFailureText(failure: .page("Error: HTTP 401")).details == "Error: HTTP 401")
        #expect(!JSAppFailureText(failure: .page("Error: HTTP 401")).message.contains("401"))
        #expect(JSAppFailureText(failure: .page("")).details == nil)
        #expect(JSAppFailureText(failure: .timedOut).details == nil)
        #expect(JSAppFailureText(failure: .message("No network")).message == "No network")
    }
}
