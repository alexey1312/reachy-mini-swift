import ReachyDesign
import ReachyKit
import ReachyMedia
import SwiftUI

/// The live picture, judged by the owner. "I can see it" waits for a stream, because a pass
/// over a black frame would be a wrong line in the report.
struct RobotCheckCameraStep: View {
    let model: RobotCheckModel

    private var isStreaming: Bool {
        model.camera?.phase == .streaming
    }

    var body: some View {
        OnboardingStepScaffold(
            title: String(localized: .reachy("Look through its eyes")),
            message: String(localized: .reachy("This is what your robot's camera sees right now. Wave at it."))
        ) {
            RobotPictureSection(camera: model.camera, robot: model.session)
        } actions: {
            if model.obstacle(for: .camera) != nil {
                RobotCheckContinueButton(model: model)
            } else {
                ReachyActionButton(.reachy("I can see it"), fullWidth: true) { model.sawPicture(true) }
                    .disabled(!isStreaming)
                ReachyActionButton(.reachy("I can't see it"), emphasis: .standard, fullWidth: true) {
                    model.sawPicture(false)
                }
                RobotCheckSkipButton(model: model)
            }
        }
    }
}

/// The robot's own answer to a voice, as in the first run.
struct RobotCheckMicrophoneStep: View {
    let model: RobotCheckModel

    @Environment(\.reachyPreviewMode) private var previewMode

    var body: some View {
        OnboardingStepScaffold(
            title: String(localized: .reachy("Say hello")),
            message: String(
                localized: .reachy("Speak near your robot. Its microphones tell this screen when they hear a voice.")
            )
        ) {
            if let obstacle {
                RobotCheckObstacleSection(reason: obstacle)
            } else {
                RobotHearingSection(hearing: model.hearing)
            }
        } actions: {
            if obstacle == nil, model.hearing == .listening {
                ReachyActionButton(.reachy("It doesn't hear me"), emphasis: .standard, fullWidth: true) {
                    model.heardNothing()
                }
                RobotCheckSkipButton(model: model)
            } else {
                RobotCheckContinueButton(model: model)
            }
        }
        .task {
            guard !previewMode, obstacle == nil else { return }
            await model.listen()
        }
    }

    private var obstacle: RobotCheckPlan.Reason? {
        model.obstacle(for: .microphone)
    }
}

/// The daemon's test sound, judged by the owner.
struct RobotCheckSoundStep: View {
    let model: RobotCheckModel

    @Environment(\.reachyPreviewMode) private var previewMode

    var body: some View {
        OnboardingStepScaffold(
            title: String(localized: .reachy("Hear its voice")),
            message: String(localized: .reachy("Play a sound on your robot and set a volume that suits the room."))
        ) {
            if let obstacle {
                RobotCheckObstacleSection(reason: obstacle)
            } else {
                RobotVolumeSection(audio: model.audio, session: model.session, showsHint: model.hasPlayedSound)
            }
        } actions: {
            actions
        }
        .task {
            guard !previewMode, obstacle == nil else { return }
            await model.audio.loadSpeaker(session: model.session)
        }
    }

    private var obstacle: RobotCheckPlan.Reason? {
        model.obstacle(for: .sound)
    }

    @ViewBuilder
    private var actions: some View {
        if obstacle != nil {
            RobotCheckContinueButton(model: model)
        } else if model.hasPlayedSound {
            ReachyActionButton(.reachy("I heard it"), fullWidth: true) { model.heardSound(true) }
            playButton(.reachy("Play again"), emphasis: .standard)
            ReachyActionButton(.reachy("I didn't hear it"), emphasis: .quiet, fullWidth: true) {
                model.heardSound(false)
            }
        } else {
            playButton(.reachy("Play a sound"), emphasis: .prominent)
            RobotCheckSkipButton(model: model)
        }
    }

    private func playButton(_ title: LocalizedStringResource, emphasis: ButtonEmphasis) -> some View {
        ReachyActionButton(title, emphasis: emphasis, fullWidth: true) {
            Task { await model.playTestSound() }
        }
        .disabled(model.audio.isBusy)
    }
}
