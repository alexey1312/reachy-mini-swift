import Foundation
@testable import ReachyKit
import Testing

@Suite("Robot check plan")
struct RobotCheckPlanTests {
    private static let good = MotorProbe.expected.map { MotorProbe.Reading(angles: $0) }

    /// Runs the motor step, with the readings given.
    private static func plan(readings: [MotorProbe.Reading?]) -> RobotCheckPlan {
        var plan = RobotCheckPlan()
        _ = plan.handle(.begin)
        _ = plan.handle(.runMotors(isAwake: true))
        for reading in readings { _ = plan.handle(.motionEnded(ticket: plan.ticket, .done(reading: reading))) }
        _ = plan.handle(.motionEnded(ticket: plan.ticket, .done(reading: nil)))
        return plan
    }

    @Test("motors that reach both poses pass")
    func pass() {
        var plan = Self.plan(readings: Self.good)
        #expect(plan.asksAboutMovement)
        _ = plan.handle(.sawMovement(true))
        #expect(plan.result(.motors) == .init(.pass, .movedAsCommanded))
    }

    @Test("a stuck motor is a problem, and the evidence names it")
    func stuck() {
        let readings = MotorProbe.expected.map { angles -> MotorProbe.Reading? in
            var angles = angles
            angles[RobotMotor.neck3.rawValue] = 0.6
            return MotorProbe.Reading(angles: angles)
        }
        let plan = Self.plan(readings: readings)
        #expect(plan.result(.motors) == .init(.problem, .missedPosition))
        #expect(plan.evidence.filter { $0.verdict == .problem }.map(\.motor) == [.neck3])
    }

    /// The robot said that the joints moved. The owner looks at the robot, so they win.
    @Test("the owner who saw nothing overrules a clean measurement")
    func ownerSawNothing() {
        var plan = Self.plan(readings: Self.good)
        _ = plan.handle(.sawMovement(false))
        #expect(plan.result(.motors) == .init(.problem, .ownerSawNoMovement))
    }

    /// The owner sees a movement, not nine motors.
    @Test("the owner who saw it does not make an unmeasured motor healthy")
    func unmeasured() {
        var plan = Self.plan(readings: [nil, nil])
        _ = plan.handle(.sawMovement(true))
        #expect(plan.result(.motors) == .init(.notChecked, .noMeasurement))
    }

    @Test("a fault that the robot reports stays after a later clean status")
    func faultStays() {
        var plan = Self.plan(readings: Self.good)
        _ = plan.handle(.faultsReported(MotorFaults(motorsOff: ["stewart_2"])))
        _ = plan.handle(.faultsReported(MotorFaults()))
        #expect(plan.result(.motors) == .init(.problem, .robotReportsFault))
    }

    @Test("a check that skips each step has no pass and no motion")
    func skipAll() {
        var plan = RobotCheckPlan()
        var effects = plan.handle(.begin)
        for _ in RobotCheckPlan.Part.allCases { effects += plan.handle(.next) }
        #expect(plan.screen == .report)
        #expect(effects.isEmpty)
        #expect(plan.restoration == .notNeeded)
        #expect(RobotCheckPlan.Part.allCases.allSatisfy { plan.result($0) == .init(.notChecked, .skipped) })
    }

    @Test("a step that could not run keeps its reason, and a finding wins over it")
    func passOver() {
        var plan = RobotCheckPlan()
        _ = plan.handle(.begin)
        _ = plan.handle(.passOver(.appRunning))
        #expect(plan.result(.motors) == .init(.notChecked, .appRunning))
        #expect(plan.screen == .part(.camera))
        _ = plan.handle(.faultsReported(MotorFaults(motorsOff: ["stewart_1"])))
        #expect(plan.result(.motors) == .init(.problem, .robotReportsFault))
    }

    @Test("a robot that slept is woken first and sleeps again at the end")
    func asleep() {
        var plan = RobotCheckPlan()
        _ = plan.handle(.begin)
        var motions: [RobotCheckPlan.Motion] = []
        var effects = plan.handle(.runMotors(isAwake: false))
        while case let .move(motion, ticket)? = effects.first {
            motions.append(motion)
            effects = plan.handle(.motionEnded(ticket: ticket, .done(reading: nil)))
        }
        #expect(motions == [.wake, .probe(0), .probe(1), .returnToStart])
        for _ in RobotCheckPlan.Part.allCases { effects += plan.handle(.next) }
        #expect(effects == [.move(.sleep, ticket: plan.ticket)])
        _ = plan.handle(.motionEnded(ticket: plan.ticket, .done(reading: nil)))
        #expect(plan.screen == .report)
        #expect(plan.restoration == .restored)
    }
}
