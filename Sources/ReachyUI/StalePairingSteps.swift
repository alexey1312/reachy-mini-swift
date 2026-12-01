import ReachyDesign
import SwiftUI

/// How to remove a pairing that the robot no longer has. Onboarding and the recovery
/// console both show it, because either one can be the first to connect to a robot that
/// was reset.
///
/// The screen can only tell the person what to do: iOS gives an app no way to remove a
/// pairing. Daemon 1.14.0 forgets the old pairing on its side at every start, so a robot
/// on 1.14 or later should not need this (`docs/research/ble-provisioning.md`).
struct StalePairingSteps: View {
    var body: some View {
        Section {
            Label(.reachy("Open Settings, then Bluetooth."), systemImage: "1.circle")
            Label(.reachy("Tap ⓘ beside ReachyMini, or beside the name you gave the robot."), systemImage: "2.circle")
            Label(.reachy("Tap \"Forget This Device\"."), systemImage: "3.circle")
            Label(.reachy("Return to this app and tap \"Try again\"."), systemImage: "4.circle")
        } footer: {
            Text(.reachy("iOS gives an app no way to remove a pairing, so only you can do this step."))
        }
    }
}
