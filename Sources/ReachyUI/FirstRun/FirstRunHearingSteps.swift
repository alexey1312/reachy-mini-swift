import ReachyDesign
import ReachyKit
import SwiftUI

/// The robot's microphones, judged by the robot rather than by this device.
///
/// Its array reports `speech_detected` beside the direction of arrival, on the same
/// snapshot the twin reads, so the check is the robot itself saying it heard a voice.
/// A robot that reports no direction at all — no array, or firmware below 2.1.0 —
/// says so and lets the owner on.
struct FirstRunMicrophoneStep: View {
    let model: FirstRunModel

    @Environment(\.reachyPreviewMode) private var previewMode

    var body: some View {
        OnboardingStepScaffold(
            title: String(localized: .reachy("Say hello")),
            message: String(
                localized: .reachy("Speak near your robot. Its microphones tell this screen when they hear a voice.")
            )
        ) {
            RobotHearingSection(hearing: model.hearing)
        } actions: {
            if model.hearing == .listening {
                FirstRunSkipButton(model: model)
            } else {
                ReachyActionButton(.reachy("Continue"), fullWidth: true) {
                    model.advance()
                }
            }
        }
        .task {
            guard !previewMode else { return }
            await model.listen()
        }
    }
}

/// The robot's speaker: the daemon's own test sound — over the relay through
/// `play_sound`, which is all the LAN route calls — and the level beside it.
struct FirstRunSpeakerStep: View {
    let model: FirstRunModel

    @Environment(\.reachyPreviewMode) private var previewMode

    var body: some View {
        let audio = model.audio
        OnboardingStepScaffold(
            title: String(localized: .reachy("Hear its voice")),
            message: String(localized: .reachy("Play a sound on your robot and set a volume that suits the room."))
        ) {
            RobotVolumeSection(audio: audio, session: model.session, showsHint: model.needsHelp)
        } actions: {
            if model.hasPlayedSound {
                ReachyActionButton(.reachy("I heard it"), fullWidth: true) {
                    model.advance()
                }
                ReachyActionButton(.reachy("Play again"), emphasis: .standard, fullWidth: true) {
                    Task { await model.playTestSound() }
                }
                .disabled(audio.isBusy)
                ReachyActionButton(.reachy("I didn't hear it"), emphasis: .quiet, fullWidth: true) {
                    model.showHelp()
                }
            } else {
                ReachyActionButton(.reachy("Play a sound"), fullWidth: true) {
                    Task { await model.playTestSound() }
                }
                .disabled(audio.isBusy)
                FirstRunSkipButton(model: model)
            }
        }
        .task {
            guard !previewMode else { return }
            await audio.loadSpeaker(session: model.session)
        }
    }
}
