import Foundation
import ReachyKit

/// What the flow reads off the link beside its steps. A file of its own because
/// `OnboardingModel.swift` is near SwiftLint's length limit.
extension OnboardingModel {
    /// The phone keeps a pairing that the robot no longer has, so every step that needs
    /// Bluetooth shows how to remove it instead. Read off the link rather than kept as a
    /// step, because the robot can say so at any moment: on connect, or with a drop later.
    var showsStalePairing: Bool {
        guard session?.pairingIsStale == true else { return false }
        switch step {
        case .scan, .pin, .name, .network: return true
        // After a join the robot is on the network, and the rest needs no Bluetooth.
        case .joining: return joinState != .joined
        // Nothing is linked yet on the welcome screen, and the handoff needs no Bluetooth.
        case .welcome, .handoff: return false
        }
    }

    /// Whether the robot has the chosen network saved, so the password may stay empty.
    var robotHasSavedNetwork: Bool {
        !ssid.isEmpty && session?.savedNetworks?.contains(ssid) == true
    }
}
