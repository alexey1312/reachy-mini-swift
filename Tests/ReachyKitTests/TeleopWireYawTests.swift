import Foundation
@testable import ReachyKit
import simd
import Testing

/// The daemon's side of `TeleopTarget.wireYaw`: how it reads the head's yaw, and what
/// it then does with the body (`inverse_kinematics_safe`, reachy_mini#1640).
private enum DaemonBodyYaw {
    static let reach = 65.0 * .pi / 180

    static func joint(head: simd_double3x3, body: Double) -> Double {
        // Column-major storage: `rotation[column][row]`, so this is the first row.
        let read = atan2(-head[1][0], head[0][0])
        return read + min(max(body - read, -reach), reach)
    }
}

@Suite("The head yaw on the wire")
struct TeleopWireYawTests {
    private static let degree = Double.pi / 180
    private static let tilts = [-40.0, -20, -10, 0, 10, 20, 40]

    /// A head turned past the body, at every tilt the pad, the slider and the
    /// headphones can ask for, on both sides of the robot.
    private static var turnedHeads: [TeleopTarget] {
        var targets: [TeleopTarget] = []
        for side in [-1.0, 1] {
            for body in stride(from: 100.0, through: 160, by: 5) {
                for lead in stride(from: 0.0, through: 40, by: 10) {
                    for roll in tilts {
                        for pitch in tilts {
                            targets.append(TeleopTarget(
                                roll: roll * degree,
                                pitch: pitch * degree,
                                yaw: side * min(body + lead, 180) * degree,
                                bodyYaw: side * body * degree
                            ))
                        }
                    }
                }
            }
        }
        return targets
    }

    private static func swing(_ target: TeleopTarget, head: simd_double3x3) -> Double {
        abs(DaemonBodyYaw.joint(head: head, body: target.bodyYaw) - target.bodyYaw)
    }

    @Test("the body stays where it was asked to be, at every tilt")
    func bodyStays() {
        let swings = Self.turnedHeads.map { target in
            Self.swing(target, head: RigidTransform.rotation(
                rpy: SIMD3(target.roll, target.pitch, target.wireYaw)
            ))
        }
        #expect((swings.max() ?? .infinity) < 1e-9)
    }

    /// Without this the test above could pass over a model that never swings.
    @Test("the yaw as asked for swings the body")
    func unlimitedYawSwings() {
        let swings = Self.turnedHeads.map { target in
            Self.swing(target, head: RigidTransform.rotation(
                rpy: SIMD3(target.roll, target.pitch, target.yaw)
            ))
        }
        #expect((swings.max() ?? 0) > 200 * Self.degree)
    }

    /// The daemon composes its sway on the left of the target, in the world's axes.
    @Test("the daemon's speech sway does not swing the body either")
    func bodyStaysUnderSway() {
        var worst = 0.0
        for target in Self.turnedHeads {
            let head = RigidTransform.rotation(rpy: SIMD3(target.roll, target.pitch, target.wireYaw))
            for (roll, pitch) in [(1.0, 1.0), (1, -1), (-1, 1), (-1, -1)] {
                for yaw in [-1.0, 1] {
                    let sway = RigidTransform.rotation(rpy: SIMD3(
                        roll * 3.375 * Self.degree,
                        pitch * 6.75 * Self.degree,
                        yaw * 11.25 * Self.degree
                    ))
                    worst = max(worst, Self.swing(target, head: sway * head))
                }
            }
        }
        #expect(worst < 90 * Self.degree)
    }

    @Test("a head that is not turned to the back goes out as asked")
    func ordinaryYawIsUntouched() {
        for yaw in stride(from: -130.0, through: 130, by: 10) {
            let target = TeleopTarget(
                roll: 40 * Self.degree, pitch: -40 * Self.degree, yaw: yaw * Self.degree
            )
            #expect(target.wireYaw == target.yaw)
        }
    }

    @Test("a level head stops 18° short of the back")
    func levelLimit() {
        #expect(abs(TeleopTarget(yaw: .pi).wireYaw - 162 * Self.degree) < 1e-12)
        #expect(abs(TeleopTarget(yaw: -.pi).wireYaw + 162 * Self.degree) < 1e-12)
    }

    @Test("both channels send the limited yaw")
    func bothChannels() throws {
        let target = TeleopTarget(
            roll: -10 * Self.degree, pitch: 20 * Self.degree, yaw: .pi, bodyYaw: 160 * Self.degree
        )
        let json = try JSONSerialization.jsonObject(with: SetTargetClient.encode(target)) as? [String: Any]
        let head = json?["target_head_pose"] as? [String: Double]
        #expect(head?["yaw"] == target.wireYaw)
        #expect(target.wireYaw < target.yaw)

        let expected = RigidTransform.rowMajorValues(RigidTransform.transform(
            translation: .zero, rpy: SIMD3(target.roll, target.pitch, target.wireYaw)
        ))
        #expect(RemoteTeleopChannel.payload(for: target)["head"] == .array(expected.map(RemoteValue.number)))
    }
}
