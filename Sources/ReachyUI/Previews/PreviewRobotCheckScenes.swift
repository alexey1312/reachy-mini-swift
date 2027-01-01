@testable import ReachyKit
@testable import ReachyUI
import SwiftUI

extension PreviewScene {
    static let motorFaults = MotorFaults(
        motorsOff: ["stewart_3", "left_antenna"],
        hardwareErrors: ["stewart_3": ["Overload Error"]]
    )

    /// Neck motor 3 stays at its neutral angle and misses both poses.
    static let stuckProbes = MotorProbe.expected.map { angles in
        var angles = angles
        angles[RobotMotor.neck3.rawValue] = 0.62
        return angles
    }

    static let passedEvents: [RobotCheckPlan.Event] = [
        .sawMovement(true), .next, .answer(.init(.pass, .ownerConfirmed)),
        .answer(.init(.pass, .robotHeardVoice)), .answer(.init(.pass, .ownerConfirmed)),
    ]

    /// Fixed, so the text of the report is the same on each machine and in each release.
    static let reportContext = RobotCheckModel.ReportContext(
        app: AppVersion(version: "0.9.0", build: "400"),
        platform: "iOS 27.0.0",
        now: { Date(timeIntervalSince1970: 1_798_800_000) }
    )

    static func checkSession(
        state: Components.Schemas.DaemonState = .running,
        motorMode: Components.Schemas.MotorControlMode = .enabled,
        runningApp: RobotAppStatus? = nil,
        faults: MotorFaults? = nil
    ) -> RobotSession {
        .preview(
            status: .preview(
                state: state,
                motorMode: motorMode,
                controlLoop: ControlLoopStats(frequencyHz: 49.6, maxIntervalSeconds: 0.021, errorCount: 0),
                version: "1.16.0",
                motorFaults: faults
            ),
            runningApp: runningApp
        )
    }

    static func robotCheck(_ model: RobotCheckModel) -> some View {
        RobotCheckFlow(model: model) {}
            .preview()
    }

    static func robotHealthWithMotorFaults() -> some View {
        NavigationHost {
            RobotHealthScreen(model: .preview(), motorFaults: motorFaults) {}
        }
        .preview()
    }

    static func robotWithMotorFaults() -> some View {
        NavigationHost {
            RobotScreen(session: checkSession(faults: motorFaults))
        }
        .preview()
    }
}
