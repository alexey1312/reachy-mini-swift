import ReachyDesign
import ReachyKit
import ReachyMedia
import SwiftUI

// The picture, the voice, the volume and the resting motors, as form sections. The first
// run and the robot check draw the same ones, so a robot answers alike in both.

/// Where a limp robot's motors lie.
struct SleepPoseSection: View {
    let check: SleepPoseCheck

    var body: some View {
        switch check {
        case .reading:
            Section {
                HStack(spacing: Space.sm) {
                    ProgressView()
                    Text(.reachy("Reading the motors…"))
                        .foregroundStyle(.secondary)
                }
            }
        case .checked(.inPosition):
            Section {
                Label(.reachy("Every motor is where it should be"), systemImage: "checkmark.circle")
                    .foregroundStyle(Tone.success.style)
            }
        case .checked(.unavailable):
            Section {
                Label(
                    .reachy("This robot does not report its motors one by one, so their position cannot be checked."),
                    systemImage: "info.circle"
                )
            }
        case let .checked(.outOfPosition(misplaced, swaps)):
            FirstRunMisplacedMotors(misplaced: misplaced, swaps: swaps)
        }
    }
}

/// The robot's camera, or the reason for no picture.
struct RobotPictureSection: View {
    let camera: CameraSession?
    var robot: RobotSession?
    var footer: LocalizedStringResource?

    var body: some View {
        Section {
            if let camera {
                CameraViewport(session: camera, robot: robot)
                    .frame(height: Metrics.stepPicture)
                    .listRowInsets(EdgeInsets())
            } else {
                ContentUnavailableView(
                    .reachy("No live view"),
                    systemImage: "video.slash",
                    description: Text(
                        .reachy(
                            "The video connection to the robot did not open, so there is no picture to check."
                        )
                    )
                )
            }
        } footer: {
            if let footer {
                Text(footer)
            }
        }
    }
}

/// What the robot says about the voice it listens for.
struct RobotHearingSection: View {
    let hearing: RobotHearing

    var body: some View {
        Section {
            switch hearing {
            case .listening:
                HStack(spacing: Space.sm) {
                    ProgressView()
                    Text(.reachy("Listening…"))
                        .foregroundStyle(.secondary)
                }
            case .heard:
                Label(.reachy("Your robot heard you"), systemImage: "checkmark.circle")
                    .foregroundStyle(Tone.success.style)
                    .transition(.opacity)
            case .unsupported:
                Label(
                    .reachy("This robot cannot report what it hears, so there is nothing to check."),
                    systemImage: "info.circle"
                )
            }
        } footer: {
            if hearing == .unsupported {
                Text(.reachy("Its microphone array needs firmware 2.1.0 or later to report a voice."))
            }
        }
        .animation(Motion.stateChange, value: hearing)
    }
}

/// The robot's volume, and what refused when something did.
struct RobotVolumeSection: View {
    @Bindable var audio: AudioSettingsModel
    let session: RobotSession
    var showsHint = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack {
                    Label(.reachy("Volume"), systemImage: "speaker.wave.2")
                    Spacer()
                    Text(.reachy("\(Int(audio.speakerPercent.rounded()))%"))
                        .font(Typography.consoleLine)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .animation(Motion.stateChange, value: Int(audio.speakerPercent.rounded()))
                }
                // Written once a gesture ends, never on each change — the model's
                // rule, and the reason it is shared with Settings.
                Slider(value: $audio.speakerPercent, in: 0 ... 100, step: 1) { editing in
                    guard !editing else { return }
                    Task { await audio.commitSpeaker(session: session) }
                }
                .accessibilityLabel(Text(.reachy("Volume")))
            }
            .disabled(audio.speaker == nil)
        } footer: {
            if showsHint {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "Below about half volume the robot is hard to hear. Turn it up and play the sound again."
                    )
                )
            }
        }
        if let message = audio.errorMessage {
            Section {
                ReachyErrorRow(message)
            }
        }
    }
}
