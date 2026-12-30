import Foundation
@testable import ReachyKit
import Testing

/// Walks the real `RobotSession` through a dance, a sleep and a stop that overlap.
///
/// **A dance that starts after its play timed out is not in the rule about one motion.**
/// The daemon still loads the dataset then, and no client can take the request back.
/// It can also start just before a sleep that is already on its way.
/// The sleep stops such a dance, and the rule about the motors holds that.
@MainActor
@Suite("Walk: a dance and a sleep", .serialized)
struct DanceAndSleepWalkTests {
    enum Transport: String, CaseIterable, Sendable { case lan, relay }

    /// All that the walk compares. What is not here cannot make two states different.
    struct Key: Hashable, Sendable {
        var daemon: WalkDaemon.State
        var activity: String
        var transition: String
        var isStartingMove: Bool
        var isAwake: Bool
        var hasError: Bool
        var plays: Int
        var sleeps: Int
        var stops: Int
    }

    @MainActor
    final class Run: WalkRun {
        let daemon: WalkDaemon
        let session: RobotSession
        let transport: Transport
        private var channel: WalkDataChannel?
        private var tasks: [Task<Void, Never>] = []
        private var plays = 0, sleeps = 0, stops = 0

        init(_ transport: Transport, refuses: Bool) async throws {
            self.transport = transport
            daemon = WalkDaemon(refusesSecondMotion: refuses, answersSleepAtItsEnd: transport == .relay)
            var configuration = RobotSession.Configuration()
            configuration.pollInterval = .milliseconds(10)
            configuration.movePollInterval = .milliseconds(5)
            configuration.leadInDuration = 0
            configuration.moveCompletionTimeout = .seconds(60)
            let defaults = try #require(UserDefaults(suiteName: "DanceAndSleepWalk"))
            let lan = WalkLANClient(daemon: daemon)
            session = RobotSession(
                configuration: configuration, playbacks: MovePlaybackStore(defaults: defaults)
            ) { _ in lan }
            session.knownRobots = KnownRobotStore(defaults: defaults)
            switch transport {
            case .lan: #expect(await session.connect(to: .init(host: "127.0.0.1")))
            case .relay:
                let channel = WalkDataChannel(daemon: daemon)
                self.channel = channel
                #expect(await session.connect(using: RemoteRobotConnection(channel: channel, timeout: .seconds(60))))
            }
            await settle()
        }

        var key: Key {
            let activity = switch session.moveActivity {
            case nil: "none"
            case let .playing(playback): playback.uuid == session.leadInUUID ? "leading in" : "playing"
            case .stopping: "stopping"
            case let .recentring(uuid): uuid == nil ? "asks for neutral" : "recentring"
            }
            return Key(
                daemon: daemon.state, activity: activity,
                transition: session.powerTransition.map { "\($0)" } ?? "none",
                isStartingMove: session.isStartingMove, isAwake: session.isAwake,
                hasError: session.robotError != nil, plays: plays, sleeps: sleeps, stops: stops
            )
        }

        /// Waits until nothing changes. A walk to the first frame is read each 100 ms, so it needs longer.
        /// A walk to the first frame is read every 100 ms.
        func settle() async {
            await settle { session.leadInUUID == nil ? 7 : 27 }
        }

        var moves: [String] {
            var result: [String] = []
            // `MovesModel.robotTakesAPlay(_:)`.
            if plays < 1, !session.isStartingMove, !session.isStoppingMove, !session.isRecentring,
               session.powerTransition == nil, session.isAwake { result.append("tap: dance") }
            // `RobotScreen` shows "Go to sleep" for an awake robot, and a spinner during a transition.
            if sleeps < 1, session.powerTransition == nil, session.isAwake { result.append("tap: go to sleep") }
            // `MoveActivityBar` shows Stop for a move that plays.
            if stops < 1, session.currentMove != nil, !session.isStoppingMove { result.append("tap: stop") }
            let state = daemon.state
            for request in Set(state.waiting).sorted() {
                result.append("robot takes: \(request.rawValue)")
            }
            if transport == .lan, state.waiting.contains(.play) { result.append("the play times out") }
            if state.lateDances > 0 { result.append("the late dance starts") }
            for motion in Set(state.motions).sorted() {
                result.append("robot ends: \(motion.rawValue)")
            }
            return result
        }

        func apply(_ move: String) async {
            switch move {
            case "tap: dance":
                plays += 1
                tasks.append(Task { try? await session.playMove(dataset: "library", move: "wave") })
            case "tap: go to sleep":
                sleeps += 1
                tasks.append(Task { await session.sleep() })
            case "tap: stop":
                stops += 1
                tasks.append(Task { _ = await session.stopMove() })
            case "the play times out": daemon.timeOutPlay()
            case "the late dance starts": daemon.startLateDance()
            default:
                let name = String(move.split(separator: " ").last ?? "")
                if move.hasPrefix("robot takes"), let request = WalkDaemon.Request(rawValue: name) {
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
                daemon.close()
                try? await Task.sleep(for: .milliseconds(3))
            }
            tasks.forEach { $0.cancel() }
            channel?.close()
        }
    }

    typealias Rule = WalkRule<Key>

    static let drop: Rule = ("the motors stay on during a dance", { !$0.daemon.dropped })
    static let overlap: Rule = ("one motion at a time", { !$0.daemon.overlapped })
    static let silent: Rule = ("a sleep that did not happen says so", {
        $0.sleeps == 0 || $0.transition != "none" || !$0.daemon.motorsAreOn || $0.hasError
    })
    static let goals: [Rule] = [
        ("a dance plays", { $0.activity == "playing" && $0.daemon.motions == [.dance] }),
        ("the robot sleeps after a dance", { $0.daemon.slept && $0.daemon.danced && !$0.daemon.motorsAreOn }),
        ("a stop puts the head back", { $0.stops == 1 && $0.activity == "recentring" }),
    ]

    /// The shortest traces that broke a rule before the fix, as usual tests.
    @Test("a trace that cut the motors under a dance ends in a sleep", arguments: [
        [
            "tap: dance",
            "robot takes: walk",
            "robot ends: walk",
            "tap: go to sleep",
            "robot takes: play",
            "robot takes: sleep",
            "robot ends: sleep",
            "robot takes: motorsOff",
        ],
        [
            "tap: dance",
            "robot takes: walk",
            "robot ends: walk",
            "tap: go to sleep",
            "the play times out",
            "robot takes: sleep",
            "the late dance starts",
            "robot ends: sleep",
            "robot takes: motorsOff",
        ],
    ])
    func traces(moves: [String]) async throws {
        let run = try await Run(.lan, refuses: false)
        for move in moves {
            #expect(run.moves.contains(move))
            await run.apply(move)
        }
        let key = run.key
        #expect(!key.daemon.dropped)
        #expect(key.daemon.slept)
        #expect(key.transition == "none")
        await run.finish()
    }

    /// The screen disables its rows, but a play can come from a place with no rows.
    @Test("a play during a sleep is refused and does not stop the sleep")
    func playDuringSleep() async throws {
        let run = try await Run(.lan, refuses: false)
        await run.apply("tap: go to sleep")
        await run.apply("robot takes: sleep")
        #expect(run.key.daemon.motions == [.sleep])

        await #expect(throws: ReachyKitError.moveBusy) {
            try await run.session.playMove(dataset: "library", move: "wave")
        }

        #expect(run.key.daemon.motions == [.sleep])
        #expect(run.key.daemon.waiting.isEmpty)
        await run.finish()
    }

    /// One walk for each daemon and each link, and each rule in every state of it.
    @Test("a dance, a sleep and a stop", arguments: Transport.allCases, [false, true])
    func walk(transport: Transport, refuses: Bool) async throws {
        let report = try await replayWalk(
            "dance \(transport.rawValue) \(refuses ? "1.15.1" : "1.11.0")",
            rules: [Self.drop, Self.overlap, Self.silent], goals: Self.goals
        ) { try await Run(transport, refuses: refuses) }
        #expect(report.trace == nil, "\(report.rule ?? "")")
        #expect(report.missed == [])
        #expect(report.isComplete)
    }
}
