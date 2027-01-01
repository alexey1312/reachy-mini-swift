import Foundation
import OpenAPIRuntime

/// What the daemon says is wrong with the motors.
///
/// `motor_control_mode` is the last mode that somebody asked for. It stays `enabled`
/// when a motor switches itself off after an overload. These two fields say so
/// (pollen-robotics/reachy_mini#1756). That change was still open on 2027-01-01, so no
/// released daemon sends them, and ``Components/Schemas/DaemonStatus/motorFaults`` is
/// then `nil`: "does not say", which is not "nothing is wrong".
public struct MotorFaults: Hashable, Sendable {
    /// Motors without torque on a robot that is enabled, by the daemon's names.
    public var motorsOff: [String]
    /// The errors of each motor, by the daemon's names.
    public var hardwareErrors: [String: [String]]

    public init(motorsOff: [String] = [], hardwareErrors: [String: [String]] = [:]) {
        self.motorsOff = motorsOff
        self.hardwareErrors = hardwareErrors
    }

    public var isEmpty: Bool {
        motorsOff.isEmpty && hardwareErrors.isEmpty
    }

    /// Each motor that either field names, once: first in the robot's order, then the
    /// names that this app does not know.
    public var motorNames: [String] {
        let names = Set(motorsOff).union(hardwareErrors.keys)
        let known = RobotMotor.allCases.map(\.daemonName).filter(names.contains)
        return known + names.subtracting(known).sorted()
    }

    /// Both readings together. A fault that one check saw stays in the report when the
    /// next status no longer carries it.
    public func merging(_ other: MotorFaults) -> MotorFaults {
        MotorFaults(
            motorsOff: motorsOff + other.motorsOff.filter { !motorsOff.contains($0) },
            hardwareErrors: hardwareErrors.merging(other.hardwareErrors) { old, new in
                old + new.filter { !old.contains($0) }
            }
        )
    }
}

public extension RobotMotor {
    /// The name in `assets/config/hardware_config.yaml`, which the daemon reports by.
    var daemonName: String {
        switch self {
        case .base: "body_rotation"
        case .neck1: "stewart_1"
        case .neck2: "stewart_2"
        case .neck3: "stewart_3"
        case .neck4: "stewart_4"
        case .neck5: "stewart_5"
        case .neck6: "stewart_6"
        case .rightAntenna: "right_antenna"
        case .leftAntenna: "left_antenna"
        }
    }

    init?(daemonName: String) {
        guard let motor = Self.allCases.first(where: { $0.daemonName == daemonName }) else { return nil }
        self = motor
    }
}

public extension Components.Schemas.DaemonStatus {
    /// `nil` when this daemon does not report motor faults: a release without the fields,
    /// a simulator, a stopped backend, or a relayed status.
    ///
    /// Read by hand from untyped values. A field of another shape reads as absent, and the
    /// rest of the status still decodes.
    var motorFaults: MotorFaults? {
        guard let status = backendStatus?.value1 else { return nil }
        let off = (status.motorsOff?.value as? [(any Sendable)?])?.compactMap { $0 as? String }
        let errors = (status.hardwareErrors?.value as? [String: (any Sendable)?])?
            .compactMapValues { value -> [String]? in
                let list = (value as? [(any Sendable)?])?.compactMap { $0 as? String }
                return list?.isEmpty == false ? list : nil
            }
        guard off != nil || errors != nil else { return nil }
        return MotorFaults(motorsOff: off ?? [], hardwareErrors: errors ?? [:])
    }
}

public extension RobotSession {
    /// The faults that the last status names, or `nil` when there is none or the robot
    /// does not say.
    var reportedMotorFaults: MotorFaults? {
        lastStatus?.motorFaults.flatMap { $0.isEmpty ? nil : $0 }
    }
}
