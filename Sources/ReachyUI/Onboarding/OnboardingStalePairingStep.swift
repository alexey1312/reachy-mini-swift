import ReachyDesign
import ReachyKit
import SwiftUI

/// Takes the place of any step that needs Bluetooth while the phone keeps a pairing the
/// robot no longer has. Nothing over Bluetooth works until the person removes it, so the
/// step only says how, and then scans again.
struct OnboardingStalePairingStep: View {
    let model: OnboardingModel

    var body: some View {
        OnboardingStepScaffold(
            title: String(localized: .reachy("This phone has an old pairing with the robot")),
            message: String(
                localized: .reachy(
                    // swiftlint:disable:next line_length
                    "The robot was reset or reinstalled, so it no longer has the pairing that this phone keeps. The phone and the robot cannot connect until the phone forgets that pairing."
                )
            )
        ) {
            StalePairingSteps()
        } actions: {
            ReachyActionButton(.reachy("Try again"), fullWidth: true) {
                model.scanAgain()
            }
        }
    }
}
