import Foundation
@testable import ReachyKit
import Testing

/// The small movement of the robot check. The numbers are geometry and arithmetic only:
/// no test here says how a real robot moves.
@Suite("Motor probe")
struct MotorProbeTests {
    private static func reading(_ angles: [Double]) -> MotorProbe.Reading? {
        MotorProbe.Reading(angles: angles)
    }

    @Test("the expected angles are the cranks that hold each pose", arguments: [0, 1])
    func expectedAnglesComeFromTheSolver(index: Int) throws {
        let target = MotorProbe.targets[index]
        let pose = RigidTransform.transform(
            translation: SIMD3(target.x, target.y, target.z),
            rpy: SIMD3(target.roll, target.pitch, target.yaw)
        )
        let cranks = try #require(StewartIK(geometry: RobotDescriptionFixture.geometry())
            .solve(headPose: pose, bodyYaw: target.bodyYaw))
        let solved = [target.bodyYaw] + cranks + [target.antennaRight, target.antennaLeft]
        for (motor, angle) in zip(RobotMotor.allCases, solved) {
            #expect(abs(angle - MotorProbe.expected[index][motor.rawValue]) < 0.005, "\(motor.daemonName): \(angle)")
        }
    }

    /// The reason for two poses: a motor that does not move misses one of them from
    /// wherever it stands.
    @Test("a motor that stands still is a problem from each angle", arguments: RobotMotor.allCases)
    func stuckMotorFails(motor: RobotMotor) {
        for step in -300 ... 300 {
            let stuck = Double(step) / 100
            let readings = MotorProbe.expected.map { angles -> MotorProbe.Reading? in
                var angles = angles
                angles[motor.rawValue] = stuck
                return Self.reading(angles)
            }
            let evidence = MotorProbe.evidence(from: readings)
            #expect(evidence[motor.rawValue].verdict == .problem, "stuck at \(stuck)")
            #expect(evidence.count { $0.verdict == .pass } == 8)
        }
    }

    @Test("a motor that arrives within the tolerance passes")
    func arrivedMotorPasses() {
        let readings = MotorProbe.expected.map { Self.reading($0.map { $0 + 0.1 }) }
        #expect(MotorProbe.evidence(from: readings).allSatisfy { $0.verdict == .pass })
    }

    @Test("nothing measured is never a pass")
    func unmeasuredIsNotChecked() {
        let first = Self.reading(MotorProbe.expected[0])
        for readings in [[], [first], [first, nil], [nil, first], [nil, nil]] as [[MotorProbe.Reading?]] {
            #expect(MotorProbe.evidence(from: readings).allSatisfy { $0.verdict == .notChecked })
        }
    }

    @Test("a reading needs each of the nine motors, as numbers")
    func incompleteReading() {
        #expect(Self.reading(Array(repeating: 0, count: 8)) == nil)
        #expect(Self.reading(Array(repeating: .nan, count: 9)) == nil)
        #expect(MotorProbe.Reading(nil) == nil)
    }

    @Test("one bad frame does not move the middle value")
    func medianIgnoresOneFrame() throws {
        let good = try #require(Self.reading(MotorProbe.expected[0]))
        let bad = try #require(Self.reading(Array(repeating: 3, count: 9)))
        #expect(MotorProbe.Reading.median(of: [good, bad, good]) == good)
        #expect(MotorProbe.Reading.median(of: []) == nil)
    }
}
