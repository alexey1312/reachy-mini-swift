@testable import ReachyMedia
import ReachyTestSupport
import Testing

/// Walks the real `CallLifecycle` through each order of taps, system answers and robot changes.
///
/// The reducer is real. `World` is written by hand from `RobotCallController`, `CameraSession`
/// and `ViewportModel`, because LiveCommunicationKit does not run off a device.
@Suite("Walk: the call and the microphone")
struct CallMicrophoneWalkTests {
    enum Transport: Hashable { case lan, relay }

    struct Core: Hashable {
        var lifecycle = CallLifecycle()
        func hash(into hasher: inout Hasher) {
            hasher.combine(lifecycle.state)
            hasher.combine(lifecycle.attempt)
        }
    }

    struct World: Hashable {
        var transport: Transport
        var core = Core()
        /// `CameraSession.isMicEnabled`, which each new peer's track copies.
        var mic = false
        /// Tasks of `setMicEnabled(true)` that wait for the permission answer.
        var enables = 0
        /// Starts that wait for the permission answer. A start is named by its attempt.
        var asks: [Int] = []
        /// `conversationUUID`.
        var current: Int?
        /// Starts that the system took and did not perform yet.
        var starts: [Int] = []
        /// Conversations that the system shows as connected.
        var live: [Int] = []
        /// End requests of the app that the system did not answer yet.
        var ends: [Int] = []
        /// The controller holds the session weakly, and on the LAN the viewport drops it.
        var hasSession = true
        /// `ViewportModel.cameraSession` is not nil.
        var hadCamera = true
        var isAwake = true
        /// The camera view, and thus the microphone button, is on the screen.
        var isOnScreen = true
        /// The viewport shows the 3D model in place of the camera.
        var showsModel = false
        /// The permission was given before, so `setMicEnabled(true)` ends before the next event.
        var isQuick = false
        var allowsReset = true
        /// The last thing that the person or the end of a call asked for.
        var wantsMic = false

        var state: CallLifecycle.State { core.lifecycle.state }
        var hasButton: Bool { isOnScreen && isAwake && !showsModel }

        /// `RobotCallController.attempt(of:)`.
        func attempt(of conversation: Int) -> Int {
            conversation == current ? core.lifecycle.attempt : CallLifecycle.unknownAttempt
        }

        /// `RobotCallController.run(_:)`. `action` is the conversation of the system action.
        mutating func send(_ event: CallLifecycle.Event, action: Int? = nil) {
            noteWish(of: event)
            for effect in core.lifecycle.handle(event) {
                perform(effect, of: event, action: action)
            }
            if state == .idle { current = nil }
            settle()
        }

        /// From the event and not from the effect: a rule that reads `applyMic(false)`
        /// cannot see that the effect is absent.
        private mutating func noteWish(of event: CallLifecycle.Event) {
            switch event {
            case .muteTapped, .performedMute(isMuted: true, _): wantsMic = false
            case .sessionBecameIneligible, .managerReset: if state != .idle { wantsMic = false }
            case let .performedEnd(attempt), let .endRefused(attempt):
                if state != .idle, attempt == core.lifecycle.attempt { wantsMic = false }
            default: break
            }
        }

        private mutating func perform(_ effect: CallLifecycle.Effect, of event: CallLifecycle.Event, action: Int?) {
            switch effect {
            case .requestMicPermission: asks.append(core.lifecycle.attempt)
            case .requestStart:
                current = core.lifecycle.attempt
                starts.append(core.lifecycle.attempt)
            case .performEndAction: if let current { ends.append(current) }
            case let .applyMic(enabled): applyMic(enabled)
            case .fulfillPendingAction: if let action { fulfill(event, action) }
            case .reportEnded: live.removeAll { $0 == current }
            case .takeAudioOwnership, .performMuteAction, .failPendingAction,
                 .reportStartedConnecting, .reportConnected, .donate: break
            }
        }

        /// `CameraSession.setMicEnabled(_:)`.
        private mutating func applyMic(_ enabled: Bool) {
            guard enabled else {
                mic = false
                enables = 0
                return
            }
            guard hasSession else { return }
            if isQuick { mic = true } else { enables = min(enables + 1, 2) }
        }

        private mutating func fulfill(_ event: CallLifecycle.Event, _ action: Int) {
            if case .performedStart = event { live.append(action) }
            if case .performedEnd = event { live.removeAll { $0 == action } }
        }

        /// `ViewportModel.stopCamera()` runs once, when the camera goes: the LAN session is
        /// dropped, and the relay's is muted. Then `RootCallLifecycle.callMustEnd`.
        mutating func settle() {
            let streams = isAwake && !showsModel && (state != .idle || isOnScreen)
            if hadCamera, !streams {
                if transport == .lan { hasSession = false }
                mic = false
                enables = 0
                wantsMic = false
            }
            hadCamera = streams
            if state != .idle, !isAwake || !streams { send(.sessionBecameIneligible(.remoteEnded)) }
        }
    }

    typealias Move = (label: String, node: World)

    static func moves(_ world: World) -> [Move] {
        taps(world) + permissionAnswers(world) + systemAnswers(world) + surroundings(world)
    }

    private struct Moves {
        let world: World
        var result: [Move] = []

        mutating func move(_ label: String, _ change: (inout World) -> Void) {
            var next = world
            change(&next)
            result.append((label, next))
        }
    }

    private static func taps(_ world: World) -> [Move] {
        var moves = Moves(world: world)
        if world.hasButton {
            if world.mic {
                if world.state == .active {
                    moves.move("tap: mute") {
                        // The system performs the mute action; its delay is left out.
                        $0.send(.muteTapped)
                        $0.send(.performedMute(isMuted: true, attempt: $0.attempt(of: $0.current ?? 0)))
                    }
                } else {
                    moves.move("tap: mute") { $0.send(.muteTapped) }
                }
            } else if world.state != .idle || world.core.lifecycle.attempt < 3 {
                moves.move("tap: unmute") {
                    let wasActive = $0.state == .active
                    $0.wantsMic = true
                    $0.hasSession = true
                    $0.send(.unmuteTapped)
                    if wasActive {
                        $0.send(.performedMute(isMuted: false, attempt: $0.attempt(of: $0.current ?? 0)))
                    }
                }
            }
            if world.state == .active, world.ends.count < 2 {
                moves.move("tap: end") { $0.send(.endTapped) }
            }
        }
        return moves.result
    }

    private static func permissionAnswers(_ world: World) -> [Move] {
        var moves = Moves(world: world)
        for attempt in world.asks {
            moves.move("permission granted for \(attempt)") {
                $0.asks.removeAll { $0 == attempt }
                $0.send(.micPermissionGranted(attempt: attempt))
            }
            moves.move("permission refused for \(attempt)") {
                $0.asks.removeAll { $0 == attempt }
                $0.send(.micPermissionDenied(attempt: attempt))
            }
        }
        return moves.result
    }

    private static func systemAnswers(_ world: World) -> [Move] {
        var moves = Moves(world: world)
        for uuid in world.starts {
            moves.move("system performs start \(uuid)") {
                $0.starts.removeAll { $0 == uuid }
                $0.send(.performedStart(attempt: $0.attempt(of: uuid)), action: uuid)
            }
            moves.move("system refuses start \(uuid)") {
                $0.starts.removeAll { $0 == uuid }
                $0.send(.startFailed(attempt: uuid))
            }
        }
        for uuid in world.live {
            moves.move("lock screen: end \(uuid)") {
                $0.send(.performedEnd(attempt: $0.attempt(of: uuid)), action: uuid)
            }
        }
        for uuid in Set(world.ends).sorted() {
            if world.live.contains(uuid) {
                moves.move("system performs end \(uuid)") {
                    $0.ends.removeAll { $0 == uuid }
                    $0.send(.performedEnd(attempt: $0.attempt(of: uuid)), action: uuid)
                }
            }
            moves.move("system refuses end \(uuid)") {
                $0.ends.removeAll { $0 == uuid }
                $0.send(.endRefused(attempt: uuid))
            }
        }
        return moves.result
    }

    private static func surroundings(_ world: World) -> [Move] {
        var moves = Moves(world: world)
        if world.enables > 0 {
            moves.move("the microphone task ends") {
                $0.enables -= 1
                $0.mic = true
            }
        }
        moves.move(world.isAwake ? "robot sleeps" : "robot wakes") {
            $0.isAwake.toggle()
            $0.settle()
        }
        moves.move(world.isOnScreen ? "leave the camera" : "open the camera") {
            $0.isOnScreen.toggle()
            $0.settle()
        }
        moves.move(world.showsModel ? "show the camera" : "show the 3D model") {
            $0.showsModel.toggle()
            $0.settle()
        }
        if world.allowsReset { moves.move("system resets the manager") {
            $0.starts = []
            $0.live = []
            $0.send(.managerReset)
        } }
        return moves.result
    }

    typealias Rule = (name: String, holds: (World) -> Bool)

    static var shown: Rule { ("a live microphone has a call or a button on the screen", {
        !$0.mic || $0.state != .idle || $0.hasButton
    }) }
    static var wanted: Rule { ("the microphone opens only while the person wants it", { !$0.mic || $0.wantsMic }) }
    static var sameCall: Rule { ("the app and the system name the same call", {
        switch $0.state {
        case .active: $0.live == [$0.current]
        case .starting: $0.live.isEmpty
        case .idle: $0.live.isEmpty
        }
    }) }

    static var goals: [(name: String, isReached: (World) -> Bool)] { [
        ("a call is up with a live microphone", { $0.state == .active && $0.mic }),
        ("a call is up and muted", { $0.state == .active && !$0.mic && $0.enables == 0 && !$0.wantsMic }),
        ("a call goes on away from the camera", { $0.state == .active && !$0.isOnScreen }),
        ("a refused start opens the bare microphone", { $0.state == .idle && $0.mic && $0.isOnScreen }),
    ] }

    private func walk(_ transport: Transport, _ rule: Rule, quick: Bool = false, reset: Bool = true) -> Walker<World>
        .Report
    {
        let report = Walker(moves: Self.moves, rules: [rule], goals: Self.goals, limit: 400_000)
            .walk(from: World(transport: transport, isQuick: quick, allowsReset: reset))
        print(
            "WALK call \(transport) quick \(quick) reset \(reset) | \(rule.name)",
            "| nodes \(report.nodes) depth \(report.depth)",
            "complete \(report.isComplete) missed \(report.missedGoals) | \(report.trace)"
        )
        return report
    }

    @Test("a live microphone is never hidden", arguments: [Transport.lan, .relay], [false, true])
    func hidden(transport: Transport, quick: Bool) {
        #expect(walk(transport, Self.shown, quick: quick).trace == [])
    }

    @Test("a late answer does not open the microphone", arguments: [Transport.lan, .relay], [false, true])
    func late(transport: Transport, quick: Bool) {
        #expect(walk(transport, Self.wanted, quick: quick).trace == [])
    }

    @Test("the app and the system agree about the call", arguments: [Transport.lan, .relay], [false, true])
    func agree(transport: Transport, reset: Bool) {
        #expect(walk(transport, Self.sameCall, quick: true, reset: reset).trace == [])
    }

    @Test("the walk reaches each goal", arguments: [Transport.lan, .relay])
    func reachesGoals(transport: Transport) {
        let report = walk(transport, ("no rule", { _ in true }))
        #expect(report.missedGoals == [])
        #expect(report.isComplete)
    }
}
