import Foundation
import ReachyKit

/// What the flow reads off the link beside its steps. A file of its own because
/// `OnboardingModel.swift` is near SwiftLint's length limit, and so are the read-only
/// properties below: nothing here writes to the model.
extension OnboardingModel {
    var availability: BLEAvailability {
        session?.availability ?? .unknown
    }

    var discovered: [BLEPeripheralSnapshot] {
        session?.discovered ?? []
    }

    var networks: [String] {
        session?.networks ?? []
    }

    var attemptsBeforeLockout: Int {
        session?.pin.attemptsBeforeLockout ?? BLEPinSession.freeAttempts
    }

    /// The robot was already on a network when it was unlocked, so the whole Wi-Fi part
    /// of the flow is optional for it.
    var isAlreadyOnNetwork: Bool {
        session?.networkStatus?.mode == .wlan
    }

    var ssid: String {
        (selectedSSID ?? manualSSID).trimmingCharacters(in: .whitespaces)
    }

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
        // An update drops the link by design: the new daemon restarts the Bluetooth service.
        case .welcome, .update, .handoff: return false
        }
    }

    /// Whether the robot has the chosen network saved, so the password may stay empty.
    var robotHasSavedNetwork: Bool {
        !ssid.isEmpty && session?.savedNetworks?.contains(ssid) == true
    }
}
