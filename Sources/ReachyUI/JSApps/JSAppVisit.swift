import Foundation
import ReachyKit

/// One visit to a hosted web app, from the tap on Open to the robot being ours
/// again, as one function: `update(_:_:)` takes the state and an event, changes the
/// state and answers the work to start (ADR 0006, decision 3).
///
/// A pure reducer because the visit is made of work that overlaps. The reader taps
/// twice, closes while central still answers, signs out, or leaves the app, and each
/// of these can arrive between any two steps. `JSAppVisitWalkTests` walks every order
/// of them over this function, and `JSAppVisitHost` runs the effects.
///
/// ```
/// idle ─► preparing ─► checking ─► asking ─► stopping ─┐
///                          └───────────────────────────┤
///                     over the relay: lending ◄────────┤
///                                        └─► open ◄────┘ on the LAN
///                                             │
///                          idle / failed ◄─ returning ◄─ leaving
/// ```
///
/// **Every piece of work carries a ticket, and the state knows only the newest.** An
/// answer with another ticket is late: the step it belongs to has ended, and it
/// changes nothing.
enum JSAppVisit {
    struct State: Hashable {
        var phase: Phase = .idle
        /// The app of this visit, and of the failure on screen after it.
        var app: JSApp?
        /// The full-screen cover is up. It stays up through a second try, so that one
        /// cover never leaves while the next one arrives.
        var isCovered = false
        /// This app's relay session ended for the page, and is owed back.
        var isLent = false
        /// The page got as far as `live` in this visit, so a failure is a stop and not a
        /// failed open.
        var wasLive = false
        /// The app is in the background, where the system stops its clocks.
        var isInBackground = false
        /// The work under way. Only its answer is heard.
        var ticket = 0
    }

    enum Phase: Hashable {
        case idle
        /// The narrow sign-in, and the robot as central lists it through that sign-in.
        case preparing
        /// Reading which app holds the robot.
        case checking
        /// The reader decides about the app on the robot.
        case asking(Running)
        case stopping
        /// Nothing was lent and no page opened. An alert over the list says why.
        case refused(Failure)
        /// This app's session ended. Central still has to list the robot as free.
        case lending
        case open(Page)
        /// The page puts the robot to sleep. It has `leaveTimeout` to say so.
        case leaving(page: Int, Ending)
        /// The page is gone, and this app dials the robot again.
        case returning(Ending)
        /// The cover says why the app did not open, or stopped.
        case failed(Failure)
    }

    /// The Python app that holds the robot. The name is the daemon's, the title is for
    /// the reader.
    struct Running: Hashable {
        let name: String
        let title: String
    }

    struct Page: Hashable {
        /// Which page speaks. A message from a page that was torn down is late too.
        let id: Int
        var step: Step = .load
        /// The page started to reach the robot, so it can hold a session, and closing
        /// has to wait for it. This stays true when the page reloads.
        var mayHoldRobot = false
    }

    enum Step: Int, Hashable, CaseIterable {
        case load, link, session, wake, live
    }

    enum Ending: Hashable {
        case closed
        case failed(Failure)
    }

    enum Failure: Hashable {
        /// The page said nothing new for `openTimeout`.
        case timedOut
        /// Central did not list the robot as free after this app's session ended.
        case robotBusy
        /// The page's own words.
        case page(String)
        /// A sentence that is ready for the reader: from the sign-in, central, the
        /// daemon, or the web view that could not load the page.
        case message(String)
    }

    enum Event: Hashable {
        // The reader
        case open(JSApp)
        case stopRunningApp
        case keepRunningApp
        case close
        case tryAgain
        case dismissFailure
        // Answers
        case prepared(ticket: Int, Answer)
        case checked(ticket: Int, Check)
        case stopped(ticket: Int, Answer)
        case robotFree(ticket: Int, Bool)
        /// `true` when the session is connected again. Otherwise the gate is on screen.
        case returned(ticket: Int, Bool)
        case deadlinePassed(ticket: Int)
        // The page
        case page(id: Int, PageEvent)
        // The app around the visit
        case signedOut
        /// The session ended or moved to another robot while nothing was lent.
        case robotLost
        case background(Bool)
    }

    enum Answer: Hashable {
        case done
        /// The reader put the sign-in sheet away, or the call was abandoned.
        case cancelled
        case failed(String)
    }

    enum Check: Hashable {
        /// Nothing holds the robot.
        case free(isRelayed: Bool)
        case running(Running)
        /// An app is on its way out. Nobody has to decide about it.
        case stopping
        case cancelled
        case failed(String)
    }

    enum PageEvent: Hashable {
        case step(Step)
        /// The page leaves by itself.
        case leaving
        case left
        case closeRequested
        /// The page reported a fatal error. Its code still runs and can let go.
        case failed(String)
        /// The page did not load, or its process ended. Nothing is left to ask.
        case died(String)
    }

    enum Effect: Hashable {
        case prepare(JSApp, ticket: Int)
        case check(ticket: Int)
        /// `nil` waits for an app that already stops.
        case stop(name: String?, ticket: Int)
        /// Ends this app's relay session and waits until central lists the robot free.
        case lend(ticket: Int)
        case showPage(JSApp, id: Int)
        case askPageToLeave(id: Int)
        case dropPage
        case takeBack(ticket: Int)
        case startDeadline(Deadline, ticket: Int)
        case forgetSignIn
    }

    enum Deadline: Hashable {
        case opening, leaving

        /// Opening: how long the page may say nothing new. A Space that slept builds
        /// its container first, so this is generous, and every step starts it again.
        /// Leaving: the bound of the reference host (`useHostBridge.ts`), above the
        /// page's own 6.5 s for the sleep.
        var duration: Duration {
            switch self {
            case .opening: .seconds(60)
            case .leaving: .milliseconds(9500)
            }
        }
    }
}
