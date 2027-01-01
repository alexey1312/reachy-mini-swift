import Foundation

/// The small movement that shows if each motor follows its command.
///
/// The daemon does not say which motor is off (``MotorFaults``), so the check looks at the
/// result instead. The robot walks to two poses, and each measured joint is compared with
/// the angle that holds the pose.
///
/// - **Two poses, far enough apart.** Each motor must travel more than twice the tolerance
///   between them. So a motor that stays where it is misses at least one of the two, from
///   wherever it stands. `MotorProbeTests` holds that for each motor.
/// - **The movement is small.** The head goes 1 cm down and 1 cm up, the body turns 14° to
///   each side and carries the head, and the antennas swing. All of it is inside the range
///   that the joystick uses, and the daemon still applies its own limits.
/// - **The angles are a cache of a solve**, as those of `SleepPosition` are: the cranks
///   that hold each pose, from this app's own `StewartIK`. The tests derive them again.
///
/// **The tolerance is not calibrated on a real robot.** In MuJoCo (daemon 1.16.0,
/// 2027-01-01) the largest miss was 0.02 rad. A real neck carries the head against
/// gravity, and its play and its sag are not known here.
///
/// **A pass is not a healthy motor.** It says that the motor reached two poses. In the
/// neck, five motors hold the head, and they can push a sixth one that has no torque close
/// to its angle.
public enum MotorProbe {
    /// Radians, about 9°. The largest miss that still counts as arrived. Not calibrated.
    public static let tolerance = 0.15
    /// Seconds for each walk.
    public static let moveDuration: TimeInterval = 1
    /// Time for the joints to come to rest before they are read. Not calibrated.
    public static let settleTime: Duration = .milliseconds(400)
    /// Readings for each pose. The middle one counts, so one bad frame decides nothing.
    public static let readingsPerPose = 3

    public static let targets: [TeleopTarget] = [
        TeleopTarget(z: -0.01, yaw: 0.25, bodyYaw: 0.25, antennaLeft: 0.6, antennaRight: -0.6),
        TeleopTarget(z: 0.01, yaw: -0.25, bodyYaw: -0.25, antennaLeft: -0.3, antennaRight: 0.3),
    ]

    /// Radians for each target, in ``RobotMotor`` order.
    public static let expected: [[Double]] = [
        [0.25, 0.4018, -0.4018, 0.4018, -0.4018, 0.4018, -0.4018, -0.6, 0.6],
        [-0.25, 0.8746, -0.8746, 0.8746, -0.8746, 0.8746, -0.8746, 0.3, -0.3],
    ]

    /// Nine measured angles, in ``RobotMotor`` order.
    public struct Reading: Hashable, Sendable {
        public let angles: [Double]

        /// `nil` unless the frame carries each of the nine motors. A robot before 1.10.0
        /// sends no neck motors over the relay.
        public init?(_ frame: RobotStateFrame?) {
            guard let head = frame?.headJoints, head.count == 7,
                  let antennas = frame?.antennas, antennas.count == 2 else { return nil }
            self.init(angles: head + antennas)
        }

        public init?(angles: [Double]) {
            guard angles.count == RobotMotor.allCases.count, angles.allSatisfy(\.isFinite) else { return nil }
            self.angles = angles
        }

        /// The middle value of each motor over several frames.
        public static func median(of readings: [Reading]) -> Reading? {
            guard !readings.isEmpty else { return nil }
            return Reading(angles: RobotMotor.allCases.map { motor in
                readings.map { $0.angles[motor.rawValue] }.sorted()[readings.count / 2]
            })
        }
    }

    /// What one motor did.
    public struct Evidence: Hashable, Sendable {
        public let motor: RobotMotor
        /// Radians, the largest distance from a commanded angle. `nil` when a pose was not
        /// measured, and then the motor is not checked.
        public let largestError: Double?

        public init(motor: RobotMotor, largestError: Double?) {
            self.motor = motor
            self.largestError = largestError
        }

        public var verdict: RobotCheckPlan.Verdict {
            guard let largestError else { return .notChecked }
            return largestError <= MotorProbe.tolerance ? .pass : .problem
        }
    }

    /// One entry for each motor. Both poses must be measured, because one pose alone
    /// cannot tell a motor that moved from one that already stood there.
    public static func evidence(from readings: [Reading?]) -> [Evidence] {
        let measured = readings.count == targets.count ? readings.compactMap(\.self) : []
        return RobotMotor.allCases.map { motor in
            guard measured.count == targets.count else { return Evidence(motor: motor, largestError: nil) }
            let errors = zip(measured, expected).map { abs($0.angles[motor.rawValue] - $1[motor.rawValue]) }
            return Evidence(motor: motor, largestError: errors.max())
        }
    }
}
