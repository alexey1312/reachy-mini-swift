import ReachyDesign
import ReachyKit
import SwiftUI

/// The robot moves a little, the app compares each motor with its command, and the owner
/// says what they saw.
///
/// A sleeping robot passes the first run's resting check before it is woken, for the first
/// run's reason: two swapped cables drive each motor to the other's target.
struct RobotCheckMotorsStep: View {
    let model: RobotCheckModel

    @Environment(\.reachyPreviewMode) private var previewMode

    private var session: RobotSession {
        model.session
    }

    private var obstacle: RobotCheckPlan.Reason? {
        model.plan.canRunMotors ? model.obstacle(for: .motors) : nil
    }

    /// The app that holds the robot. The step names it and can stop it, as the joystick does.
    private var holder: RobotApp? {
        obstacle == .appRunning ? TeleopOwnership.app(holding: session) : nil
    }

    var body: some View {
        OnboardingStepScaffold(title: title, message: message) {
            status
            if let faults = model.plan.faults {
                MotorFaultRows(faults: faults)
            }
        } actions: {
            actions
        }
        .task(id: session.isAwake) {
            guard !previewMode else { return }
            await model.watchSleepPose()
        }
    }

    private var title: String {
        model.plan.asksAboutMovement
            ? String(localized: .reachy("Did it move?"))
            : String(localized: .reachy("Check the motors"))
    }

    private var message: String {
        String(
            localized: .reachy(
                // swiftlint:disable:next line_length
                "The robot makes a small movement and comes back. The app compares each motor with its command. Watch the head, the body and both antennas."
            )
        )
    }

    @ViewBuilder
    private var status: some View {
        if let holder {
            Section {
                Label(.reachy("\(holder.title) is using the robot."), systemImage: "app.badge")
                if let failure = model.ownership.failure {
                    ReachyErrorRow(failure)
                }
            } footer: {
                Text(.reachy("Stop the app to check the motors, or continue without this step."))
            }
        } else if let obstacle {
            RobotCheckObstacleSection(reason: obstacle)
        } else if model.plan.motion != nil {
            Section {
                HStack(spacing: Space.sm) {
                    ProgressView()
                    Text(.reachy("Moving…"))
                        .foregroundStyle(.secondary)
                }
            }
        } else if model.plan.canRunMotors {
            if !session.isAwake {
                SleepPoseSection(check: model.sleepPose)
                Section {
                    Label(
                        .reachy("The robot is asleep. It wakes up for the check and sleeps again at the end."),
                        systemImage: "moon.zzz"
                    )
                }
            }
        } else {
            measurement
        }
    }

    /// What the measurement says, before the owner's answer.
    @ViewBuilder
    private var measurement: some View {
        let evidence = model.plan.evidence
        let missed = evidence.filter { $0.verdict == .problem }.map(\.motor)
        if let failure = model.plan.probeFailure {
            RobotCheckObstacleSection(reason: failure)
        } else if !missed.isEmpty {
            Section {
                ForEach(missed, id: \.self) { motor in
                    Label(RobotMotorCaption.name(motor), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Tone.warning.style)
                }
            } header: {
                Text(.reachy("Did not follow the command"))
            }
        } else if evidence.allSatisfy({ $0.verdict == .pass }) {
            Section {
                Label(RobotCheckCaption.text(for: .movedAsCommanded), systemImage: "checkmark.circle")
                    .foregroundStyle(Tone.success.style)
            }
        } else {
            Section {
                Label(RobotCheckCaption.text(for: .noMeasurement), systemImage: "info.circle")
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if model.plan.asksAboutMovement {
            ReachyActionButton(.reachy("It moved"), fullWidth: true) { model.sawMovement(true) }
            ReachyActionButton(.reachy("It didn't move"), emphasis: .quiet, fullWidth: true) {
                model.sawMovement(false)
            }
        } else if let transition = session.powerTransition {
            PowerTransitionRow(transition: transition)
        } else if let holder {
            ReachyActionButton(.reachy("Stop the app"), fullWidth: true) {
                model.ownership.confirm(holder, session: session)
            }
            .disabled(model.ownership.isTakingOver)
            ReachyActionButton(.reachy("Continue"), emphasis: .quiet, fullWidth: true) { model.skip() }
        } else if obstacle != nil || model.plan.probeFailure != nil {
            RobotCheckContinueButton(model: model)
                .disabled(model.plan.motion != nil)
        } else if model.plan.canRunMotors {
            ReachyActionButton(.reachy("Move the robot"), fullWidth: true) { model.move() }
                .disabled(!model.canMove)
            RobotCheckSkipButton(model: model)
        }
    }
}
