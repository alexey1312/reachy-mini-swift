import Foundation
@testable import ReachyKit
import Testing

/// Walks the real `RobotSession` when the person changes the robot while a command is on its way.
@MainActor
@Suite("Walk: another robot in the middle of a command", .serialized)
struct AnotherRobotWalkTests {
    struct Key: Hashable, Sendable {
        var kitchen: WalkDaemon.State
        var office: WalkDaemon.State
        var isOnOffice: Bool
        /// The person asked for something after the change.
        var actedOnOffice: Bool
        var activity: String
        var transition: String
        var isStartingMove: Bool
        var taps: Int
        /// The kitchen's dance was stopped, and nobody asked for another.
        var stopped: Bool
    }

    @MainActor
    final class Run: WalkRun {
        let kitchen = WalkDaemon(refusesSecondMotion: true, answersSleepAtItsEnd: false, name: "kitchen")
        let office = WalkDaemon(refusesSecondMotion: true, answersSleepAtItsEnd: false, name: "office", appRuns: true)
        let session: RobotSession
        private var tasks: [Task<Void, Never>] = []
        private var isOnOffice = false, actedOnOffice = false, taps = 0, stopped = false

        init(hasLeadIn: Bool = true) async throws {
            var configuration = RobotSession.Configuration()
            configuration.pollInterval = .milliseconds(10)
            configuration.movePollInterval = .milliseconds(5)
            configuration.leadInDuration = 0
            configuration.moveCompletionTimeout = .seconds(60)
            configuration.appStopPollInterval = .milliseconds(5)
            configuration.idleResetTimeout = .milliseconds(5)
            let clients = [
                "127.0.0.1": WalkLANClient(daemon: kitchen, hasLeadIn: hasLeadIn),
                "127.0.0.2": WalkLANClient(daemon: office, hasLeadIn: hasLeadIn),
            ]
            let defaults = try #require(UserDefaults(suiteName: "AnotherRobotWalk"))
            session = RobotSession(
                configuration: configuration, playbacks: MovePlaybackStore(defaults: defaults)
            ) { try #require(clients[$0.host]) }
            session.knownRobots = KnownRobotStore(defaults: defaults)
            #expect(await session.connect(to: .init(host: "127.0.0.1")))
            await settle()
        }

        var key: Key {
            let activity = switch session.moveActivity {
            case nil: "none"
            case .playing: "playing"
            case .stopping: "stopping"
            case .recentring: "recentring"
            }
            return Key(
                kitchen: kitchen.state, office: office.state, isOnOffice: isOnOffice, actedOnOffice: actedOnOffice,
                activity: activity, transition: session.powerTransition.map { "\($0)" } ?? "none",
                isStartingMove: session.isStartingMove, taps: taps, stopped: stopped
            )
        }

        /// A walk to the first frame is read every 100 ms.
        func settle() async {
            await settle { session.leadInUUID == nil ? 7 : 27 }
        }

        var moves: [String] {
            var result: [String] = []
            if taps < 2, session.powerTransition == nil, session.isAwake {
                result.append("tap: go to sleep")
                if !session.isStartingMove, session.moveActivity == nil { result.append("tap: dance") }
            }
            if !isOnOffice, !stopped, session.currentMove != nil, !session.isStoppingMove {
                result.append("tap: stop")
            }
            if !isOnOffice { result.append("change to the office robot") }
            for (name, daemon) in [("kitchen", kitchen), ("office", office)] {
                let state = daemon.state
                for request in Set(state.waiting).sorted() {
                    result.append("\(name) takes: \(request.rawValue)")
                }
                for motion in Set(state.motions).sorted() {
                    result.append("\(name) ends: \(motion.rawValue)")
                }
            }
            return result
        }

        func apply(_ move: String) async {
            switch move {
            case "tap: go to sleep":
                taps += 1
                actedOnOffice = isOnOffice
                if !isOnOffice { kitchen.holdNextList() }
                tasks.append(Task { await session.sleep() })
            case "tap: dance":
                taps += 1
                actedOnOffice = isOnOffice
                stopped = stopped && isOnOffice
                tasks.append(Task { try? await session.playMove(dataset: "library", move: "wave") })
            case "tap: stop":
                stopped = true
                tasks.append(Task { _ = await session.stopMove() })
            case "change to the office robot":
                isOnOffice = true
                session.disconnect()
                _ = await session.connect(to: .init(host: "127.0.0.2"))
                // The dock's poll, which tells the session about the app.
                try? await session.refreshCurrentApp()
            default:
                let words = move.split(separator: " ").map(String.init)
                let daemon = words.first == "kitchen" ? kitchen : office
                let name = words.last ?? ""
                if words.contains("takes:"), let request = WalkDaemon.Request(rawValue: name) {
                    daemon.accept(request)
                } else if let motion = WalkDaemon.Motion(rawValue: name) {
                    daemon.end(motion)
                }
            }
            await settle()
        }

        func finish() async {
            session.disconnect()
            for _ in 0 ..< 5 {
                kitchen.close()
                office.close()
                try? await Task.sleep(for: .milliseconds(3))
            }
            tasks.forEach { $0.cancel() }
        }
    }

    typealias Rule = WalkRule<Key>

    static let goals: [Rule] = [
        ("the office robot sleeps when asked", { $0.actedOnOffice && $0.office.slept }),
        ("a command to the kitchen ends after the change", { $0.isOnOffice && !$0.actedOnOffice && $0.kitchen.slept }),
    ]

    static let rules: [Rule] = [
        ("an untouched robot gets no command", { $0.actedOnOffice || $0.office.commands.isEmpty }),
        ("a dance on the screen is a dance of this robot", {
            !$0.isOnOffice || $0.actedOnOffice || $0.activity == "none"
        }),
        ("a sleep under way is on the screen", {
            let sleeps = $0.office.waiting.contains(.sleep) || $0.office.waiting.contains(.motorsOff)
                || $0.office.motions.contains(.sleep)
            return !sleeps || $0.transition != "none"
        }),
        ("a new robot is free for a dance", {
            !$0.isOnOffice || $0.actedOnOffice || (!$0.isStartingMove && $0.transition == "none")
        }),
        ("a stopped dance does not play on", {
            // A read that waits is the Stop itself, on its way.
            !$0.stopped || !$0.kitchen.motions.contains(.dance) || $0.kitchen.waiting.contains(.list)
        }),
    ]

    @Test("a dance stopped before its play answers is stopped on the robot that the person left")
    func stopThenLeave() async throws {
        let run = try await Run()
        for move in ["tap: dance", "kitchen takes: walk", "kitchen ends: walk", "tap: stop"] {
            await run.apply(move)
        }
        #expect(run.kitchen.state.waiting == [.play])

        await run.apply("change to the office robot")
        await run.apply("kitchen takes: play")

        #expect(run.kitchen.state.danced)
        #expect(run.kitchen.state.motions.isEmpty)
        #expect(run.office.state.commands.isEmpty)
        await run.finish()
    }

    @Test("a stopped dance whose play timed out is stopped on the robot that the person left")
    func stopThenTimeOut() async throws {
        let run = try await Run()
        for move in ["tap: dance", "kitchen takes: walk", "kitchen ends: walk", "tap: stop"] {
            await run.apply(move)
        }
        await run.apply("change to the office robot")

        run.kitchen.holdNextList()
        run.kitchen.timeOutPlay()
        await run.settle()
        run.kitchen.startLateDance()
        #expect(run.kitchen.state.motions == [.dance])
        await run.apply("kitchen takes: list")

        #expect(run.kitchen.state.motions.isEmpty)
        #expect(run.office.state.commands.isEmpty)
        await run.finish()
    }

    @Test("a Stop from before a disconnect does not end the sleep that came after it")
    func stopThenReturn() async throws {
        let run = try await Run()
        for move in ["tap: dance", "kitchen takes: walk", "kitchen ends: walk", "tap: stop"] {
            await run.apply(move)
        }
        run.session.disconnect()
        #expect(await run.session.connect(to: .init(host: "127.0.0.1")))
        for move in ["tap: go to sleep", "kitchen takes: list", "kitchen takes: sleep"] {
            await run.apply(move)
        }
        #expect(run.kitchen.state.motions == [.sleep])

        // The robot sleeps, so it refuses the old play.
        await run.apply("kitchen takes: play")

        #expect(run.kitchen.state.motions == [.sleep])
        #expect(run.session.powerTransition == .goingToSleep)
        await run.finish()
    }

    /// The daemon can have no walk to the first frame, and the play is then the first request.
    @Test("a play that answers late is not shown on the next robot")
    func latePlay() async throws {
        let run = try await Run(hasLeadIn: false)
        await run.apply("tap: dance")
        #expect(run.kitchen.state.waiting == [.play])

        await run.apply("change to the office robot")
        await run.apply("kitchen takes: play")

        #expect(run.session.moveActivity == nil)
        #expect(!run.session.isStartingMove)
        await run.finish()
    }

    /// Wake-up and power off are not in the walk. These two hold the same rules for them.
    @Test("a power off for the kitchen stops nothing in the office")
    func powerOff() async throws {
        let run = try await Run()
        run.kitchen.holdNextList()
        let task = Task { await run.session.powerOff() }
        await run.settle()
        #expect(run.kitchen.state.waiting == [.list])

        await run.apply("change to the office robot")
        await run.apply("kitchen takes: list")
        await task.value

        #expect(run.office.state.commands.isEmpty)
        #expect(run.session.powerTransition == nil)
        #expect(run.session.robotError == nil)
        await run.finish()
    }

    @Test("a wake-up of the kitchen that ends late does not hide the office's sleep")
    func wake() async throws {
        let run = try await Run()
        let task = Task { await run.session.wake() }
        await run.settle()
        #expect(run.kitchen.state.waiting == [.motorsOff])

        await run.apply("change to the office robot")
        await run.apply("tap: go to sleep")
        #expect(run.session.powerTransition == .goingToSleep)
        await run.apply("kitchen takes: motorsOff")
        await task.value

        #expect(run.session.powerTransition == .goingToSleep)
        #expect(run.session.robotError == nil)
        await run.finish()
    }

    @Test("the kitchen's command never reaches the office robot")
    func walk() async throws {
        let report = try await replayWalk("another robot", rules: Self.rules, goals: Self.goals) { try await Run() }
        #expect(report.trace == nil, "\(report.rule ?? "")")
        #expect(report.missed == [])
        #expect(report.isComplete)
    }
}
