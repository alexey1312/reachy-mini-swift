import Dispatch
import ReachyKit
import ReachyTestSupport
@testable import ReachyUI
import Testing

/// Walks the real `TalkSkills.update` through each order of taps, answers and lost answers.
///
/// `World` is the robot and the network, written by hand from app 1.3.1. A call is on its
/// way, then the robot does it and answers, then the answer arrives or is lost.
@Suite("Walk: the skills of a conversation", .serialized, .timeLimit(.minutes(5)))
struct TalkSkillsWalkTests {
    private static let hub = "hub"
    private static let hubTool = "hub__light"

    struct Robot: Hashable {
        var enabled: [String: Set<String>] = ["a": [], "b": []]
        var hasHub: Bool

        func access(_ profile: String?) -> ConversationToolAccess {
            let profile = profile ?? "a"
            return ConversationToolAccess(
                profile: profile,
                isActive: profile == "a",
                isCustomized: true,
                profiles: [.init(id: "a", isActive: true), .init(id: "b")],
                enabled: enabled[profile, default: []].sorted(),
                available: [ConversationTool(id: "dance")]
                    + (hasHub ? [ConversationTool(id: hubTool, kind: .source, source: hub)] : [])
            )
        }

        var sources: ConversationToolSources {
            ConversationToolSources(sources: hasHub ? [.init(name: hub, toolCount: 1)] : [])
        }
    }

    enum Answer: Hashable {
        case access(Int, ConversationToolAccess)
        case accessWritten(Int, ConversationToolAccess)
        case sources(Int, ConversationToolSources)
        case sourcesWritten(Int, ConversationToolSources)
        case accessFailed(Int), accessWriteFailed(Int), accessWriteLost(Int)
        case sourcesFailed(Int), sourcesWriteFailed(Int), sourcesWriteLost(Int)

        var event: TalkSkills.Event {
            let refused = TalkSkills.Failure.refused("no")
            let lost = TalkSkills.Failure.unanswered("lost")
            return switch self {
            case let .access(id, access): .accessRead(id, .success(access))
            case let .accessWritten(id, access): .accessWritten(id, .success(access))
            case let .sources(id, sources): .sourcesRead(id, .success(sources))
            case let .sourcesWritten(id, sources): .sourcesWritten(id, .success(sources))
            case let .accessFailed(id): .accessRead(id, .failure(lost))
            case let .accessWriteFailed(id): .accessWritten(id, .failure(refused))
            case let .accessWriteLost(id): .accessWritten(id, .failure(lost))
            case let .sourcesFailed(id): .sourcesRead(id, .failure(lost))
            case let .sourcesWriteFailed(id): .sourcesWritten(id, .failure(refused))
            case let .sourcesWriteLost(id): .sourcesWritten(id, .failure(lost))
            }
        }
    }

    struct World: Hashable {
        var skills = TalkSkills()
        var robot: Robot
        var onTheWay: Set<TalkSkills.Effect> = []
        var answers: Set<Answer> = []
        /// What the person last asked each switch to be, while nothing said that it failed.
        var wanted: [TalkSkills.Choice: Bool] = [:]
        var taps: Int
        var failures = 1
        var offered = false
        var didLose = false

        mutating func send(_ event: TalkSkills.Event) {
            onTheWay.formUnion(skills.update(event))
            offered = offered || skills.offer != nil
        }

        var isQuiet: Bool {
            onTheWay.isEmpty && answers.isEmpty
        }

        var writes: Int {
            onTheWay.count { if case .write = $0 { true } else { false } }
                + answers.count {
                    switch $0 {
                    case .accessWritten, .accessWriteFailed, .accessWriteLost,
                         .sourcesWritten, .sourcesWriteFailed, .sourcesWriteLost: true
                    default: false
                    }
                }
        }

        /// The robot does the call, and says how the answer starts its way back.
        mutating func handle(_ effect: TalkSkills.Effect) {
            onTheWay.remove(effect)
            switch effect {
            case let .readAccess(id, profile): answers.insert(.access(id, robot.access(profile)))
            case let .readSources(id): answers.insert(.sources(id, robot.sources))
            case .askServers: break
            case let .write(id, write):
                apply(write)
                answers.insert(
                    write.profile.map { .accessWritten(id, robot.access($0)) } ?? .sourcesWritten(id, robot.sources)
                )
            }
        }

        mutating func apply(_ write: TalkSkills.Write) {
            switch write {
            case let .save(profile, changes):
                robot.enabled[profile] = Set(robot.access(profile).enabled(applying: changes))
            case let .reset(profile):
                robot.enabled[profile] = []
            case .install:
                robot.hasHub = true
            case .remove:
                robot.hasHub = false
                for profile in robot.enabled.keys {
                    robot.enabled[profile]?.remove(hubTool)
                }
            }
        }

        /// A failed save gives up what it carried, and not what was tapped after it.
        mutating func forget(_ write: TalkSkills.Write?) {
            guard case let .save(profile, changes)? = write else { return }
            for (tool, isOn) in changes {
                let choice = TalkSkills.Choice(profile: profile, tool: tool)
                if wanted[choice] == isOn, skills.waiting[choice] == nil {
                    wanted[choice] = nil
                }
            }
        }
    }

    private static func moves(from world: World) -> [(label: String, node: World)] {
        var moves: [(label: String, node: World)] = []
        func move(_ label: String, _ edit: (inout World) -> Void) {
            var next = world
            edit(&next)
            moves.append((label, next))
        }
        for effect in world.onTheWay {
            move("robot: \(effect)") { $0.handle(effect) }
            guard world.failures > 0, effect != .askServers else { continue }
            move("failed: \(effect)") { fail(effect, in: &$0) }
            if case let .write(id, write) = effect {
                move("done, answer lost: \(effect)") {
                    $0.onTheWay.remove(effect)
                    $0.failures -= 1
                    $0.didLose = true
                    $0.apply(write)
                    $0.answers.insert(write.profile == nil ? .sourcesWriteLost(id) : .accessWriteLost(id))
                }
            }
        }
        for answer in world.answers {
            move("arrives: \(answer)") {
                $0.answers.remove(answer)
                let write = $0.skills.writing?.write
                $0.send(answer.event)
                switch answer {
                case .accessWriteFailed, .accessWriteLost: $0.forget(write)
                default: break
                }
            }
        }
        if world.taps > 0 {
            taps(on: world, move)
        }
        return moves
    }

    private static func fail(_ effect: TalkSkills.Effect, in world: inout World) {
        world.onTheWay.remove(effect)
        world.failures -= 1
        switch effect {
        case let .readAccess(id, _): world.answers.insert(.accessFailed(id))
        case let .readSources(id): world.answers.insert(.sourcesFailed(id))
        case let .write(id, write):
            world.answers.insert(write.profile == nil ? .sourcesWriteFailed(id) : .accessWriteFailed(id))
        case .askServers: break
        }
    }

    private static func taps(on world: World, _ move: (String, (inout World) -> Void) -> Void) {
        func tap(_ label: String, _ event: TalkSkills.Event, _ note: @escaping (inout World) -> Void = { _ in }) {
            move("tap: \(label)") {
                $0.taps -= 1
                note(&$0)
                $0.send(event)
            }
        }
        tap("load", .load)
        if let access = world.skills.access, world.skills.canToggle {
            for tool in access.available {
                let isOn = !world.skills.isOn(tool.id)
                tap("\(tool.id) \(isOn)", .toggle(tool: tool.id, isOn: isOn)) {
                    $0.wanted[.init(profile: access.profile, tool: tool.id)] = isOn
                }
            }
        }
        if !world.skills.profiles.isEmpty {
            let other = world.skills.profile == "a" ? "b" : "a"
            tap("choose \(other)", .choose(profile: other))
        }
        // Sent even when the screen has the button off: a double tap gets here.
        tap("install", .install(name: hub))
        let canRemove = world.skills.canChangeSources && world.skills.sources?.contains(hub) == true
        tap("remove", .remove(name: hub)) {
            guard canRemove else { return }
            $0.wanted = $0.wanted.filter { $0.key.tool != hubTool }
        }
        tap("reset", .reset) {
            guard $0.skills.canReset, let profile = $0.skills.profile else { return }
            $0.wanted = $0.wanted.filter { $0.key.profile != profile }
        }
        if let offer = world.skills.offer, world.skills.canToggle {
            tap("accept", .acceptOffer) {
                for tool in offer.tools {
                    $0.wanted[.init(profile: offer.profile, tool: tool)] = true
                }
            }
        }
    }

    private static var rules: [(name: String, holds: (World) -> Bool)] { [
        ("one write at a time, so nothing installs twice", { $0.writes <= 1 }),
        ("the switch stays where the person put it", { world in
            guard let access = world.skills.access else { return true }
            return world.wanted.allSatisfy { choice, isOn in
                choice.profile != access.profile || world.skills.isOn(choice.tool) == isOn
            }
        }),
        ("the robot gets the last choice", { world in
            guard world.isQuiet else { return true }
            return world.wanted.allSatisfy { world.robot.enabled[$0.profile]?.contains($0.tool) == $1 }
        }),
        ("at rest, the switches are what the robot has, or a failure shows", { world in
            guard world.isQuiet, let access = world.skills.access else { return true }
            return world.skills.accessFailure != nil
                || access.available.allSatisfy {
                    world.skills.isOn($0.id) == world.robot.enabled[access.profile]?.contains($0.id)
                }
        }),
        ("at rest, the sources are what the robot has, or a failure shows", { world in
            guard world.isQuiet, let sources = world.skills.sources else { return true }
            return world.skills.sourcesFailure != nil || world.skills.problem != nil
                || sources.contains(hub) == world.robot.hasHub
        }),
        ("at rest, nothing waits for a call that is over", { world in
            guard world.isQuiet else { return true }
            let skills = world.skills
            return skills.writing == nil && skills.waiting.isEmpty && skills.checking == nil
                && skills.accessReading == nil && skills.sourcesReading == nil
                && (skills.profile == nil || skills.access != nil || skills.accessFailure != nil)
        }),
        ("an offer is for the personality on screen", { world in
            world.skills.offer.map { $0.profile == world.skills.profile } ?? true
        }),
    ] }

    private static var goals: [(name: String, isReached: (World) -> Bool)] { [
        ("an offer", { $0.offered }),
        ("a switch on in both personalities", { $0.robot.enabled.values.allSatisfy { $0.contains("dance") } }),
        ("the hub's tool is on", { $0.robot.enabled["a"]?.contains(hubTool) == true }),
        ("a switch waits for a save", { !$0.skills.waiting.isEmpty && $0.skills.writing != nil }),
    ] }

    private static var failureGoals: [(name: String, isReached: (World) -> Bool)] { [
        ("a lost answer, then rest", { $0.didLose && $0.isQuiet }),
        ("a failure shows", { $0.skills.problem != nil }),
    ] }

    /// What a walk found, without the world it found it in.
    private struct Finding {
        let rule: String?
        let trace: String
        let missedGoals: [String]
        let isComplete: Bool
    }

    /// On a thread of its own and one at a time. A walk takes seconds of pure work, and on the
    /// shared pool it starves the tests that measure time.
    private func report(
        from start: World,
        goals: @escaping @Sendable () -> [(name: String, isReached: (World) -> Bool)] = { [] }
    ) async -> Finding {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let report = Walker(moves: Self.moves, rules: Self.rules, goals: goals(), limit: 600_000)
                    .walk(from: start)
                continuation.resume(returning: Finding(
                    rule: report.rule,
                    trace: report.trace.joined(separator: "\n"),
                    missedGoals: report.missedGoals,
                    isComplete: report.isComplete
                ))
            }
        }
    }

    @Test("each order of taps and answers", arguments: [(false, 3, 0), (true, 2, 1)])
    func walk(hasHub: Bool, taps: Int, failures: Int) async {
        // The first reading is over: the walk is about what comes after it.
        var start = World(robot: Robot(hasHub: hasHub), taps: taps, failures: failures)
        start.send(.load)
        for effect in start.onTheWay {
            start.handle(effect)
        }
        for answer in start.answers {
            start.answers.remove(answer)
            start.send(answer.event)
        }
        let report = await report(from: start) { failures == 0 ? Self.goals : Self.failureGoals }

        #expect(report.rule == nil, "\(report.trace)")
        #expect(report.isComplete)
        #expect(report.missedGoals.isEmpty)
    }

    /// The same walk over the first reading, which has fewer taps to offer.
    @Test("each order from an empty screen")
    func walkFromEmpty() async {
        var start = World(robot: Robot(hasHub: false), taps: 2)
        start.send(.load)
        let report = await report(from: start)
        #expect(report.rule == nil, "\(report.trace)")
        #expect(report.isComplete)
    }
}
