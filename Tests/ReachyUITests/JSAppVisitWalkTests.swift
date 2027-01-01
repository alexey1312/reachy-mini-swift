import Foundation
import ReachyKit
import ReachyTestSupport
@testable import ReachyUI
import Testing

/// Every order of taps, answers, page messages, deadlines and interruptions that the
/// visit to a web app can meet, walked over the real `JSAppVisit.update`.
///
/// The world below is written by hand, and it is what the walk assumes: who holds the
/// robot, which work is under way, and that an answer can arrive after its step ended.
/// The walk sees one reducer. It does not see the tasks that run the effects
/// (`JSAppVisitHostTests`), SwiftUI, central or a robot.
@Suite("JS app visit, every order", .timeLimit(.minutes(1)))
struct JSAppVisitWalkTests {
    private typealias Visit = JSAppVisit

    private struct World: Hashable {
        enum Work: Hashable {
            case prepare, check, stop, takeBack
            /// A session that was not up had nothing to lend, and the host answers so.
            case lend(hadSession: Bool)
            case deadline(Visit.Deadline)
        }

        struct Pending: Hashable {
            let work: Work
            let ticket: Int
        }

        enum Session: Hashable {
            /// This app's session is up.
            case ours
            /// It ended for a page, and nothing was dialled since.
            case lent
            /// The connect gate is on screen.
            case gate
        }

        struct Page: Hashable {
            let id: Int
            var holdsRobot = false
        }

        var state = Visit.State()
        var pending: [Pending] = []
        var page: Page?
        /// A page that was torn down, whose last message can still be on its way.
        var droppedPage: Int?
        var session = Session.ours
        /// The first rule that one move broke, which no later state can show.
        var fault: String?

        /// Tickets only grow, so the walk would never end. Only their order against the
        /// newest matters: every late one is the same late one.
        func normalized() -> World {
            var world = self
            let pageID = page?.id
            func renamed(_ ticket: Int) -> Int {
                ticket == state.ticket ? 0 : ticket == pageID ? -1 : -2
            }
            world.pending = pending.map { Pending(work: $0.work, ticket: renamed($0.ticket)) }
            // Two late answers show every mix-up that three would.
            let late = world.pending.filter { $0.ticket != 0 }.suffix(2)
            world.pending = Array(late) + world.pending.filter { $0.ticket == 0 }
            world.page = page.map { Page(id: renamed($0.id), holdsRobot: $0.holdsRobot) }
            world.droppedPage = droppedPage.map { _ in -2 }
            world.state.ticket = 0
            switch state.phase {
            case let .open(page):
                var renamedPage = Visit.Page(id: renamed(page.id))
                renamedPage.step = page.step
                renamedPage.mayHoldRobot = page.mayHoldRobot
                world.state.phase = .open(renamedPage)
            case let .leaving(page, ending):
                world.state.phase = .leaving(page: renamed(page), ending)
            default:
                break
            }
            return world
        }
    }

    private static let app = JSApp(id: "someone/arcade", title: "Arcade")
    private static let running = Visit.Running(name: "chess", title: "Chess Coach")

    // MARK: - Moves

    private typealias Move = (label: String, node: World)

    private static func moves(isRelayed: Bool) -> (World) -> [Move] {
        { world in
            surroundings(of: world, isRelayed) + answerMoves(world, isRelayed) + pageMoves(world, isRelayed)
        }
    }

    private static func move(
        _ label: String,
        _ event: Visit.Event,
        from world: World,
        _ isRelayed: Bool,
        _ change: (inout World) -> Void = { _ in }
    ) -> Move {
        var next = world
        change(&next)
        apply(event, to: &next, isRelayed: isRelayed)
        return (label, next.normalized())
    }

    /// The reader, and what happens around the app.
    private static func surroundings(of world: World, _ isRelayed: Bool) -> [Move] {
        var moves = readerEvents.map { move($0.0, $0.1, from: world, isRelayed) }
        moves.append(move("background", .background(!world.state.isInBackground), from: world, isRelayed))
        if world.session == .ours {
            // The list is in the shell, so nobody opens an app from the gate.
            moves.append(move("open", .open(app), from: world, isRelayed))
            moves.append(move("robot lost", .robotLost, from: world, isRelayed) { $0.session = .gate })
        }
        if world.session == .gate, world.page == nil {
            var next = world
            next.session = .ours
            moves.append(("the gate connects", next.normalized()))
        }
        return moves
    }

    private static func answerMoves(_ world: World, _ isRelayed: Bool) -> [Move] {
        world.pending.enumerated().flatMap { index, pending in
            let prefix = pending.ticket == world.state.ticket ? "" : "late "
            return answers(to: pending, in: world, isRelayed: isRelayed).map { label, event in
                move(prefix + label, event, from: world, isRelayed) { next in
                    next.pending.remove(at: index)
                    if pending.work == .takeBack, next.session == .lent {
                        next.session = event == .returned(ticket: pending.ticket, true) ? .ours : .gate
                    }
                }
            }
        }
    }

    private static func pageMoves(_ world: World, _ isRelayed: Bool) -> [Move] {
        var moves: [Move] = []
        if let page = world.page {
            moves += pageEvents.map { label, event in
                move("page: \(label)", .page(id: page.id, event), from: world, isRelayed) { next in
                    switch event {
                    case .left, .died: next.page?.holdsRobot = false
                    case let .step(step) where step != .load: next.page?.holdsRobot = true
                    default: break
                    }
                }
            }
        }
        if let dropped = world.droppedPage {
            moves += pageEvents.map { label, event in
                move("dropped page: \(label)", .page(id: dropped, event), from: world, isRelayed) {
                    $0.droppedPage = nil
                }
            }
        }
        return moves
    }

    private static let readerEvents: [(String, Visit.Event)] = [
        ("stop it", .stopRunningApp), ("keep it", .keepRunningApp), ("close", .close),
        ("try again", .tryAgain), ("dismiss", .dismissFailure), ("sign out", .signedOut),
    ]

    private static let pageEvents: [(String, Visit.PageEvent)] = [
        ("loads again", .step(.load)), ("reaches", .step(.link)), ("live", .step(.live)), ("leaving", .leaving),
        ("left", .left), ("asks to close", .closeRequested), ("fails", .failed("401")), ("dies", .died("gone")),
    ]

    // One case per kind of work, so the count is the protocol's and not the function's.
    // swiftlint:disable:next cyclomatic_complexity
    private static func answers(
        to pending: World.Pending,
        in world: World,
        isRelayed: Bool
    ) -> [(String, Visit.Event)] {
        let ticket = pending.ticket
        let three: [(String, Visit.Answer)] = [("done", .done), ("cancelled", .cancelled), ("failed", .failed("no"))]
        switch pending.work {
        case .prepare:
            return three.map { ("prepared: \($0.0)", .prepared(ticket: ticket, $0.1)) }
        case .check:
            let checks: [(String, Visit.Check)] = [
                ("free", .free(isRelayed: isRelayed)), ("an app runs", .running(running)), ("an app stops", .stopping),
                ("cancelled", .cancelled), ("failed", .failed("no")),
            ]
            return checks.map { ("checked: \($0.0)", .checked(ticket: ticket, $0.1)) }
        case .stop:
            return three.map { ("stopped: \($0.0)", .stopped(ticket: ticket, $0.1)) }
        case let .lend(hadSession):
            return (hadSession ? [true, false] : [false]).map { ("robot free: \($0)", .robotFree(ticket: ticket, $0)) }
        case .takeBack:
            let outcomes = world.session == .lent ? [true, false] : [world.session == .ours]
            return outcomes.map { ("taken back: \($0)", .returned(ticket: ticket, $0)) }
        case .deadline:
            return [("deadline", .deadlinePassed(ticket: ticket))]
        }
    }

    // MARK: - The world's side of an event

    // One case per effect, for the same reason.
    // swiftlint:disable:next cyclomatic_complexity
    private static func apply(_ event: Visit.Event, to world: inout World, isRelayed: Bool) {
        let before = world.state
        let effects = Visit.update(&world.state, event)
        if isLate(event, before), world.state != before || !effects.isEmpty {
            world.fault = Rule.late
        }
        if event == .robotLost, isBeforeAPage(world.state.phase) {
            world.fault = Rule.goneRobot
        }
        for effect in effects {
            switch effect {
            case let .prepare(_, ticket): world.pending.append(.init(work: .prepare, ticket: ticket))
            case let .check(ticket): world.pending.append(.init(work: .check, ticket: ticket))
            case let .stop(_, ticket): world.pending.append(.init(work: .stop, ticket: ticket))
            case let .lend(ticket):
                world.pending.append(.init(work: .lend(hadSession: world.session == .ours), ticket: ticket))
                if world.session == .ours { world.session = .lent }
            case let .showPage(_, id):
                if world.page != nil { world.fault = Rule.onePage }
                if isRelayed, world.session == .ours { world.fault = Rule.sharedSession }
                world.page = .init(id: id)
            case .askPageToLeave:
                if world.page == nil { world.fault = Rule.onePage }
            case .dropPage:
                if world.page?.holdsRobot == true, !mayDropHolder(event) { world.fault = Rule.askedFirst }
                world.droppedPage = world.page?.id
                world.page = nil
            case let .takeBack(ticket):
                if world.page != nil { world.fault = Rule.dialledUnderPage }
                world.pending.append(.init(work: .takeBack, ticket: ticket))
            case let .startDeadline(deadline, ticket):
                world.pending.append(.init(work: .deadline(deadline), ticket: ticket))
            case .forgetSignIn:
                break
            }
        }
    }

    private static func isLate(_ event: Visit.Event, _ state: Visit.State) -> Bool {
        switch event {
        case let .prepared(ticket, _), let .checked(ticket, _), let .stopped(ticket, _), let .robotFree(ticket, _),
             let .returned(ticket, _), let .deadlinePassed(ticket):
            ticket != state.ticket
        case let .page(id, _):
            switch state.phase {
            case let .open(page): page.id != id
            case let .leaving(page, _): page != id
            default: true
            }
        default:
            false
        }
    }

    /// The phases about the robot that is connected now.
    private static func isBeforeAPage(_ phase: Visit.Phase) -> Bool {
        switch phase {
        case .preparing, .checking, .asking, .stopping, .refused, .failed: true
        case .idle, .lending, .open, .leaving, .returning: false
        }
    }

    /// Only the leave's own deadline may end a page that still holds the robot.
    private static func mayDropHolder(_ event: Visit.Event) -> Bool {
        if case .deadlinePassed = event { true } else { false }
    }

    // MARK: - Rules

    private enum Rule {
        static let late = "a late answer changes nothing"
        static let goneRobot = "a robot that is gone ends the open"
        static let onePage = "one page at a time"
        static let sharedSession = "the relay session ends before the page opens"
        static let askedFirst = "a page that can hold the robot is asked to leave first"
        static let dialledUnderPage = "the robot is never dialled while a page is up"
    }

    private static var rules: [(name: String, holds: (World) -> Bool)] { [
        (Rule.late, { $0.fault != Rule.late }),
        (Rule.goneRobot, { $0.fault != Rule.goneRobot }),
        (Rule.onePage, { $0.fault != Rule.onePage }),
        (Rule.sharedSession, { $0.fault != Rule.sharedSession }),
        (Rule.askedFirst, { $0.fault != Rule.askedFirst }),
        (Rule.dialledUnderPage, { $0.fault != Rule.dialledUnderPage }),
        ("a visit that ended owes nobody the robot", { world in
            switch world.state.phase {
            case .idle, .refused, .failed, .preparing, .checking, .asking, .stopping:
                world.session != .lent && !world.state.isLent && world.page == nil
            default: true
            }
        }),
        ("the cover is up exactly while there is something in it", { world in
            switch world.state.phase {
            case .idle, .refused: !world.state.isCovered
            case .lending, .open, .leaving, .returning, .failed: world.state.isCovered
            case .preparing, .checking, .asking, .stopping: true
            }
        }),
        ("every wait has work that ends it", { world in
            let isWaitedFor = world.pending.contains { $0.ticket == world.state.ticket }
            switch world.state.phase {
            case .preparing, .checking, .stopping, .lending, .leaving, .returning: return isWaitedFor
            case let .open(page): return page.step == .live || isWaitedFor
            case .idle, .asking, .refused, .failed: return true
            }
        }),
    ] }

    private static func goals(isRelayed: Bool) -> [(name: String, isReached: (World) -> Bool)] {
        func isLive(_ world: World) -> Bool {
            if case let .open(page) = world.state.phase { page.step == .live } else { false }
        }
        func hasFailed(_ world: World, _ failure: Visit.Failure) -> Bool { world.state.phase == .failed(failure) }
        var goals: [(name: String, isReached: (World) -> Bool)] = [
            ("the app is live", isLive),
            ("the reader is asked", { $0.state.phase == .asking(running) }),
            ("an open is refused over the list", { $0.state.phase == .refused(.message("no")) }),
            ("a page that never answers fails", { hasFailed($0, .timedOut) }),
            ("the page's own error is shown", { hasFailed($0, .page("401")) }),
            ("a second try is refused in the cover", { hasFailed($0, .message("no")) }),
        ]
        if isRelayed {
            goals += [
                ("the robot is lent", { $0.session == .lent && isLive($0) }),
                ("a busy robot is said", { hasFailed($0, .robotBusy) }),
            ]
        }
        return goals
    }

    // MARK: - Tests

    @Test("no order of events breaks a rule", arguments: [true, false])
    func everyOrder(isRelayed: Bool) {
        let walker = Walker(
            moves: Self.moves(isRelayed: isRelayed),
            rules: Self.rules,
            goals: Self.goals(isRelayed: isRelayed)
        )

        let report = walker.walk(from: World())

        #expect(report.rule == nil, "\(report.trace.joined(separator: " → "))")
        #expect(report.isComplete)
        #expect(report.missedGoals == [])
        // A walk of a few nodes would mean that the moves stopped reaching the reducer.
        #expect(report.nodes > 100)
    }
}
