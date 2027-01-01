import Foundation
@testable import ReachyKit
import ReachyTestSupport
import Testing

/// Walks the real `RobotCheckPlan` through each order of taps, answers, failures and
/// late answers, beside a small model of the robot.
///
/// The model is two facts: does the robot stand in its first pose, and is it awake. A
/// motion that fails can have moved the robot or not, so the walk takes both.
@Suite("Walk: the robot check")
struct RobotCheckWalkTests {
    typealias Plan = RobotCheckPlan

    struct Node: Hashable {
        var plan = Plan()
        var startedAwake: Bool
        var isAwake: Bool
        var isInFirstPose = true
        var flying: [Plan.Motion] = []
        var movedAfterCancel = false
        var lateAnswerCounted = false
        var showedReport = false

        init(isAwake: Bool) {
            startedAwake = isAwake
            self.isAwake = isAwake
        }

        var isAsItWas: Bool { isInFirstPose && isAwake == startedAwake }
        var isOver: Bool { plan.screen == .closed || plan.screen == .report }

        mutating func send(_ event: Plan.Event) {
            for case let .move(motion, _) in plan.handle(event) {
                flying.append(motion)
                switch motion {
                case .wake, .probe: movedAfterCancel = movedAfterCancel || plan.isCancelled
                case .returnToStart, .sleep: break
                }
            }
            showedReport = showedReport || plan.screen == .report
        }

        func sending(_ event: Plan.Event) -> Node {
            var next = self
            next.send(event)
            return next
        }

        /// The robot after the motion did what it was asked to do.
        mutating func apply(_ motion: Plan.Motion) {
            switch motion {
            case .wake: isAwake = true
            case .probe: isInFirstPose = false
            case .returnToStart: isInFirstPose = true
            case .sleep: isAwake = false
            }
        }

        func ending(_ motion: Plan.Motion, moved: Bool, _ outcome: Plan.Outcome) -> Node {
            var next = self
            next.flying.removeFirst()
            if moved { next.apply(motion) }
            next.send(.motionEnded(ticket: plan.ticket, outcome))
            return next
        }
    }

    private static let good = MotorProbe.Reading(angles: MotorProbe.expected[0])

    private static func moves(_ node: Node) -> [(label: String, node: Node)] {
        var moves: [(label: String, node: Node)] = [
            ("begin", node.sending(.begin)),
            ("run motors", node.sending(.runMotors(isAwake: node.isAwake))),
            ("saw it", node.sending(.sawMovement(true))),
            ("saw nothing", node.sending(.sawMovement(false))),
            ("fault", node.sending(.faultsReported(MotorFaults(motorsOff: ["stewart_1"])))),
            // One value for each finding: no rule reads which, and three values make the walk
            // too large to finish.
            ("answer", node.sending(.answer(.init(.pass, .robotHeardVoice)))),
            ("heard", node.sending(.found(ticket: node.plan.ticket, .init(.pass, .robotHeardVoice)))),
            // `passOver` takes the same way and only adds a reason, which no rule reads. It
            // is in `RobotCheckPlanTests`, because here it makes the walk ten times as long.
            ("next", node.sending(.next)),
            ("cancel", node.sending(.cancel)),
        ]
        let late = node.plan.ticket - 1
        for event in [
            Plan.Event.motionEnded(ticket: late, .done(reading: good)),
            .motionEnded(ticket: late, .failed(.connectionLost)),
            .found(ticket: late, .init(.pass, .robotHeardVoice)),
        ] {
            var next = node.sending(event)
            next.lateAnswerCounted = next.plan != node.plan
            moves.append(("late \(event)", next))
        }
        if let motion = node.flying.first {
            moves += [
                ("\(motion) done", node.ending(motion, moved: true, .done(reading: good))),
                ("\(motion) done, unread", node.ending(motion, moved: true, .done(reading: nil))),
                ("\(motion) failed, moved", node.ending(motion, moved: true, .failed(.connectionLost))),
                ("\(motion) failed", node.ending(motion, moved: false, .failed(.connectionLost))),
                ("\(motion) refused", node.ending(motion, moved: false, .refused(.appRunning))),
            ]
        }
        return moves
    }

    private static var rules: [(name: String, holds: (Node) -> Bool)] { [
        ("one motion at a time", { $0.flying.count <= 1 }),
        ("the plan knows its motion", { $0.flying.first == $0.plan.motion }),
        ("no wake and no probe after a cancel", { !$0.movedAfterCancel }),
        ("no late answer counts", { !$0.lateAnswerCounted }),
        ("nothing moves after the end", { !$0.isOver || $0.flying.isEmpty }),
        ("the end is the start, or the report says no", { node in
            guard node.isOver, !node.isAsItWas else { return true }
            if case .notRestored = node.plan.restoration { return true }
            return false
        }),
        ("a changed robot never closes without a report", { node in
            node.plan.screen != .closed || node.isAsItWas || node.showedReport
        }),
        ("a pass of the motors has two readings", { node in
            node.plan.result(.motors).verdict != .pass
                || node.plan.readings.compactMap(\.self).count == MotorProbe.targets.count
        }),
        ("a reported fault is a problem", {
            $0.plan.faults == nil || $0.plan.result(.motors).verdict == .problem
        }),
    ] }

    private static var goals: [(name: String, isReached: (Node) -> Bool)] { [
        ("a full check", { $0.plan.screen == .report && !$0.plan.isCancelled }),
        ("a cancel that closes", { $0.plan.screen == .closed && $0.plan.isCancelled }),
        ("a cancel that reports", { $0.plan.screen == .report && $0.plan.isCancelled }),
        ("a robot that sleeps again", { !$0.startedAwake && !$0.isAwake && $0.plan.restoration == .restored }),
        ("the question about the movement", { $0.plan.asksAboutMovement }),
        ("a cancel during a probe", { $0.plan.isCancelled && $0.plan.motion == .probe(0) }),
    ] }

    @Test("no order of events breaks a rule", arguments: [true, false])
    func walk(isAwake: Bool) {
        let goals = Self.goals.filter { isAwake ? $0.name != "a robot that sleeps again" : true }
        let report = Walker(moves: Self.moves, rules: Self.rules, goals: goals, limit: 500_000)
            .walk(from: Node(isAwake: isAwake))
        #expect(report.rule == nil, "\(report.trace)")
        #expect(report.missedGoals.isEmpty)
        #expect(report.isComplete)
    }

    /// No screen waits for something that cannot come.
    @Test("a check with a motion on its way always ends", arguments: [true, false])
    func cancelEnds(isAwake: Bool) {
        var node = Node(isAwake: isAwake)
        for event in [Plan.Event.begin, .runMotors(isAwake: isAwake), .cancel] { node.send(event) }
        #expect(node.plan.screen == .restoring)
        var steps = 0
        while let motion = node.flying.first, steps < 10 {
            node = node.ending(motion, moved: true, .done(reading: Self.good))
            steps += 1
        }
        #expect(node.plan.screen == .closed)
        #expect(node.isAsItWas)
    }
}
