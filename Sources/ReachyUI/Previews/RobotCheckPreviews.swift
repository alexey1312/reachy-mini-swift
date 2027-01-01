@testable import ReachyKit
import ReachyMedia
@testable import ReachyUI
import SwiftUI

// The robot check, one capture per state that a step can be in. Each plan is driven through its own
// events, so no reference shows a state that the check cannot reach. The camera's picture is a Metal
// layer and captures black, as in the first run.

#Preview("Robot check — start") {
    PreviewScene.robotCheck(RobotCheckModel(session: PreviewScene.checkSession(), readPose: nil))
}

// MARK: - Motors

#Preview("Robot check — motors ready") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession()))
}

#Preview("Robot check — asleep") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(motorMode: .disabled),
        sleepPose: .checked(.inPosition)
    ))
}

#Preview("Robot check — an app holds the robot") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(runningApp: .preview(.running))))
}

#Preview("Robot check — powered off") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(state: .stopped)))
}

#Preview("Robot check — moving") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(),
        events: [.runMotors(isAwake: true)]
    ))
}

#Preview("Robot check — motors followed") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(), probes: MotorProbe.expected))
}

#Preview("Robot check — a motor did not follow") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(), probes: PreviewScene.stuckProbes))
}

#Preview("Robot check — motors not measured") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(), probes: [[], []]))
}

// MARK: - Camera, microphones, sound

#Preview("Robot check — camera") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(),
        events: [.next],
        camera: .preview(.streaming)
    ))
}

#Preview("Robot check — no camera") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(), events: [.next]))
}

#Preview("Robot check — listening") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(), events: [.next, .next]))
}

#Preview("Robot check — heard") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(), events: [.next, .next], hearing: .heard
    ))
}

#Preview("Robot check — cannot report a voice") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(), events: [.next, .next], hearing: .unsupported
    ))
}

#Preview("Robot check — sound") {
    PreviewScene.robotCheck(.preview(session: PreviewScene.checkSession(), events: [.next, .next, .next]))
}

#Preview("Robot check — sound played") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(), events: [.next, .next, .next], hasPlayedSound: true
    ))
}

// MARK: - The end

#Preview("Robot check — moving back") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(),
        events: [.runMotors(isAwake: true), .cancel]
    ))
}

#Preview("Robot check — report") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(),
        events: PreviewScene.passedEvents,
        probes: MotorProbe.expected,
        context: PreviewScene.reportContext
    ))
}

// A daemon with pollen-robotics/reachy_mini#1756, which no release is yet.
#Preview("Robot check — report with faults") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(faults: PreviewScene.motorFaults),
        events: [
            .faultsReported(PreviewScene.motorFaults), .next,
            .answer(.init(.problem, .ownerSawNoPicture)), .passOver(.robotOff), .next,
        ],
        probes: PreviewScene.stuckProbes,
        context: PreviewScene.reportContext
    ))
}

#Preview("Robot check — not back in place") {
    PreviewScene.robotCheck(.preview(
        session: PreviewScene.checkSession(),
        events: [
            .runMotors(isAwake: true), .cancel, .motionEnded(ticket: 2, .failed(.connectionLost)),
            .motionEnded(ticket: 3, .refused(.connectionLost)),
        ],
        context: PreviewScene.reportContext
    ))
}

// MARK: - Where the robot reports a fault

#Preview("Robot — motor faults") {
    PreviewScene.robotWithMotorFaults()
}

#Preview("State — motor faults") {
    PreviewScene.robotHealthWithMotorFaults()
}
