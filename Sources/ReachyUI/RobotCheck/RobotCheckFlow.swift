import ReachyDesign
import ReachyKit
import ReachyMedia
import SwiftUI

/// Check the robot: motors, camera, microphones, sound, and a report for support.
///
/// One thing on each screen, in the shape of the first run, whose sections it draws. Each
/// step can be skipped, and Cancel is always there. `RobotCheckModel` brings the robot back
/// to where it was, and `RootRobotCheck` presents this.
struct RobotCheckFlow: View {
    let model: RobotCheckModel
    let close: () -> Void

    var body: some View {
        NavigationStack {
            screen
                .navigationTitle(title)
                .keepsScreenAwake()
            #if os(iOS) || os(visionOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar { toolbar }
        }
        .interactiveDismissDisabled(!model.mayDismiss)
        .onChange(of: model.session.reportedMotorFaults, initial: true) { _, faults in
            model.noteFaults(faults)
        }
        .onChange(of: model.plan.screen) { _, screen in
            guard screen == .closed else { return }
            close()
        }
    }

    private var title: LocalizedStringResource {
        switch model.plan.screen {
        case .intro, .restoring, .closed: .reachy("Check the robot")
        case .part(.motors): .reachy("Check 1 of 4")
        case .part(.camera): .reachy("Check 2 of 4")
        case .part(.microphone): .reachy("Check 3 of 4")
        case .part(.sound): .reachy("Check 4 of 4")
        case .report: .reachy("Report")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        switch model.plan.screen {
        case .intro, .part:
            ToolbarItem(placement: .cancellationAction) {
                Button(.reachy("Cancel")) { model.cancel() }
            }
        case .report:
            ToolbarItem(placement: .confirmationAction) {
                Button(.reachy("Done")) { model.cancel() }
            }
        case .restoring, .closed:
            // Nothing to press: the robot is on its way back, and that has an end.
            ToolbarItem(placement: .cancellationAction) { EmptyView() }
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch model.plan.screen {
        case .intro: RobotCheckIntro(model: model)
        case .part(.motors): RobotCheckMotorsStep(model: model)
        case .part(.camera): RobotCheckCameraStep(model: model)
        case .part(.microphone): RobotCheckMicrophoneStep(model: model)
        case .part(.sound): RobotCheckSoundStep(model: model)
        case .restoring, .closed: RobotCheckRestoring()
        case .report: RobotCheckReportScreen(model: model)
        }
    }
}

private struct RobotCheckIntro: View {
    let model: RobotCheckModel

    var body: some View {
        OnboardingStepScaffold(
            title: String(localized: .reachy("Find out what works")),
            message: String(
                localized: .reachy(
                    "Four short checks, and then a report that you can send to support. You can skip each one."
                )
            )
        ) {
            Section {
                ForEach(RobotCheckPlan.Part.allCases, id: \.self) { part in
                    Label(
                        RobotCheckCaption.title(for: part),
                        systemImage: RobotCheckCaption.systemImage(for: part)
                    )
                }
            } footer: {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The robot moves its head, body and antennas a little. Put it on a flat surface and keep your hands away."
                    )
                )
            }
        } actions: {
            ReachyActionButton(.reachy("Start the check"), fullWidth: true) { model.begin() }
        }
    }
}

private struct RobotCheckRestoring: View {
    var body: some View {
        OnboardingStepScaffold(
            title: String(localized: .reachy("One moment")),
            message: String(localized: .reachy("The robot goes back to where it was before the check."))
        ) {
            Section {
                HStack(spacing: Space.sm) {
                    ProgressView()
                    Text(.reachy("Moving back…"))
                        .foregroundStyle(.secondary)
                }
            }
        } actions: {}
    }
}

/// Why a step cannot run, in place of what the step would show.
struct RobotCheckObstacleSection: View {
    let reason: RobotCheckPlan.Reason

    var body: some View {
        Section {
            Label(RobotCheckCaption.text(for: reason), systemImage: "info.circle")
        } footer: {
            Text(.reachy("This step stays unchecked in the report."))
        }
    }
}

struct RobotCheckSkipButton: View {
    let model: RobotCheckModel

    var body: some View {
        ReachyActionButton(.reachy("Skip"), emphasis: .quiet, fullWidth: true) { model.skip() }
    }
}

/// Continue on a step that cannot run, or that has its answer.
struct RobotCheckContinueButton: View {
    let model: RobotCheckModel

    var body: some View {
        ReachyActionButton(.reachy("Continue"), fullWidth: true) { model.skip() }
    }
}
