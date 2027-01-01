import Foundation
import ReachyDesign
import ReachyKit

/// The words of a check result. `ReachyKit` has no string catalogue, so the plan names a
/// reason and this says it.
enum RobotCheckCaption {
    static func title(for part: RobotCheckPlan.Part) -> LocalizedStringResource {
        switch part {
        case .motors: .reachy("Motors")
        case .camera: .reachy("Camera")
        case .microphone: .reachy("Microphone")
        case .sound: .reachy("Sound")
        }
    }

    static func systemImage(for part: RobotCheckPlan.Part) -> String {
        switch part {
        case .motors: "gearshape.2"
        case .camera: "video"
        case .microphone: "mic"
        case .sound: "speaker.wave.2"
        }
    }

    static func text(for verdict: RobotCheckPlan.Verdict) -> LocalizedStringResource {
        switch verdict {
        case .pass: .reachy("Passed")
        case .problem: .reachy("Problem")
        case .notChecked: .reachy("Not checked")
        }
    }

    static func tone(for verdict: RobotCheckPlan.Verdict) -> Tone {
        switch verdict {
        case .pass: .success
        case .problem: .warning
        case .notChecked: .quiet
        }
    }

    static func systemImage(for verdict: RobotCheckPlan.Verdict) -> String {
        switch verdict {
        case .pass: "checkmark.circle"
        case .problem: "exclamationmark.triangle"
        case .notChecked: "minus.circle"
        }
    }

    static func text(for reason: RobotCheckPlan.Reason) -> LocalizedStringResource {
        switch reason {
        case .ownerConfirmed, .movedAsCommanded, .robotHeardVoice: passed(reason)
        case .robotReportsFault, .missedPosition, .ownerSawNoMovement, .ownerSawNoPicture, .robotHeardNothing,
             .ownerHeardNothing: problem(reason)
        default: notChecked(reason)
        }
    }

    private static func passed(_ reason: RobotCheckPlan.Reason) -> LocalizedStringResource {
        switch reason {
        case .movedAsCommanded: .reachy("Every motor followed its command.")
        case .robotHeardVoice: .reachy("The robot heard a voice.")
        default: .reachy("You confirmed it.")
        }
    }

    private static func problem(_ reason: RobotCheckPlan.Reason) -> LocalizedStringResource {
        switch reason {
        case .robotReportsFault: .reachy("The robot reports a motor fault.")
        case .missedPosition: .reachy("A motor did not follow its command.")
        case .ownerSawNoMovement: .reachy("You saw no movement.")
        case .ownerSawNoPicture: .reachy("You saw no picture.")
        case .robotHeardNothing: .reachy("The robot did not hear your voice.")
        default: .reachy("You heard no sound.")
        }
    }

    private static func notChecked(_ reason: RobotCheckPlan.Reason) -> LocalizedStringResource {
        switch reason {
        case .appRunning: .reachy("An app was using the robot.")
        case .robotBusy: .reachy("The robot was busy with another movement.")
        case .robotOff: .reachy("The robot was powered off.")
        case .asleep: .reachy("The robot was asleep.")
        case .connectionLost: .reachy("The connection to the robot was lost.")
        case .refused: .reachy("The robot refused the command.")
        case .skipped: .reachy("You skipped this step.")
        default: nothingToRead(reason)
        }
    }

    /// The robot answered, and it has not got what the step reads.
    private static func nothingToRead(_ reason: RobotCheckPlan.Reason) -> LocalizedStringResource {
        switch reason {
        case .noMeasurement: .reachy("The robot did not report the position of each motor.")
        case .noCamera: .reachy("There was no picture to check.")
        case .noMicrophoneReading: .reachy("The robot cannot report what it hears.")
        case .noSpeaker: .reachy("This robot cannot play the test sound.")
        default: .reachy("An app was using the camera.")
        }
    }
}
