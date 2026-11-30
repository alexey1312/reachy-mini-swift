#if DEBUG
    import Foundation
    import ReachyKit
    @testable import ReachyUI
    import Testing

    /// What opening a hosted JS app settles first (ADR 0006): a Python app that holds
    /// the robot would go on driving it beside the page, so the host asks, and stops
    /// the app first when the reader agrees.
    @MainActor
    @Suite("JS app open plan", .timeLimit(.minutes(1)))
    struct JSAppOpenPlanTests {
        @Test("nothing holding the robot opens at once")
        func nothingHeldOpens() {
            #expect(JSAppOpenPlan(runningApp: nil) == .open)
        }

        /// A finished or crashed app's process is gone, and so is its lock on the
        /// robot. Asking the reader to stop it would ask about nothing.
        @Test("an app that finished or crashed holds nothing")
        func endedAppOpens() {
            #expect(JSAppOpenPlan(runningApp: .preview(.done)) == .open)
            #expect(JSAppOpenPlan(runningApp: .previewCrashed) == .open)
        }

        @Test("a running or starting app is a question, naming the app")
        func busyAppAsks() {
            let app = RobotApp.previewConversation

            #expect(JSAppOpenPlan(runningApp: RobotAppStatus(app: app, state: .running)) == .ask(running: app))
            #expect(JSAppOpenPlan(runningApp: RobotAppStatus(app: app, state: .starting)) == .ask(running: app))
        }

        /// The safe way to be wrong, as `RobotAppStatus.State.isBusy` has it.
        @Test("a state the daemon has not named before counts as holding the robot")
        func unknownStateAsks() {
            let status = RobotAppStatus.preview(.unknown("paused"))

            #expect(JSAppOpenPlan(runningApp: status) == .ask(running: status.app))
        }

        /// The daemon refuses a second stop with 400, and nobody has to decide to
        /// stop an app that is already on its way out.
        @Test("an app already stopping is waited for, with no question")
        func stoppingWaits() {
            #expect(JSAppOpenPlan(runningApp: .preview(.stopping)) == .waitForRelease)
        }

        @Test("a slot seen clear opens the page")
        func releasedOpens() async {
            var asked = 0
            let release = await JSAppOpenPlan.release {
                asked += 1
                return true
            }

            #expect(release == .released)
            #expect(asked == 1)
        }

        /// The app still holds the robot, which is the state the question exists to
        /// prevent.
        @Test("a wait that ran out keeps the page shut, and says why")
        func timedOutStaysShut() async {
            let release = await JSAppOpenPlan.release { false }

            #expect(release == .failed(JSAppOpenPrompt.notReleased))
            #expect(JSAppOpenPrompt.notReleased == "The app on the robot did not stop in time.")
        }

        @Test("a refused stop keeps the page shut, in the daemon's words")
        func refusalStaysShut() async {
            let release = await JSAppOpenPlan.release { throw ReachyKitError.daemonBusy }

            #expect(release == .failed(RobotSession.message(for: ReachyKitError.daemonBusy) ?? ""))
        }

        /// An abandoned call learned nothing, so it may not put a failure on screen
        /// (`RobotSession.message(for:)`).
        @Test("a cancelled stop says nothing")
        func cancelledSaysNothing() async {
            let release = await JSAppOpenPlan.release { throw CancellationError() }

            #expect(release == .cancelled)
        }

        /// A `confirmationDialog` captures as nothing headless, so this is the only
        /// cover its words have.
        @Test("the question names the app it would stop, in its button")
        func promptNamesTheApp() {
            let prompt = JSAppOpenPrompt(running: .previewConversation)

            #expect(prompt.title == "Stop the app on the robot?")
            #expect(prompt.confirm == "Stop Conversation App and open")
            #expect(prompt.message.contains("send commands to the motors at the same time"))
            #expect(!prompt.message.contains("Conversation App"))
            #expect(JSAppOpenPrompt.failureTitle == "The web app did not open")
        }
    }
#endif
