import CoreBluetooth
import Foundation

/// A file of its own because `CoreBluetoothTransport.swift` is near SwiftLint's length limit.
extension CoreBluetoothTransport {
    /// Whether CoreBluetooth says that this phone keeps a pairing the robot no longer has.
    ///
    /// It says so in one of two ways. The connection fails with
    /// `peerRemovedPairingInformation`, or the first read or write that the phone encrypts
    /// with its old keys fails for want of authentication or encryption. The robot's GATT
    /// service asks for neither (`NoInputAgent` in `bluetooth_service.py`), so on this link
    /// both of those mean the old keys and nothing else.
    static func reportsStalePairing(_ error: (any Error)?) -> Bool {
        if let error = error as? CBError {
            return error.code == .peerRemovedPairingInformation
        }
        if let error = error as? CBATTError {
            return error.code == .insufficientAuthentication || error.code == .insufficientEncryption
        }
        return false
    }

    /// What a read, a write or a subscription fails with: a stale pairing in this module's
    /// own words, and anything else as CoreBluetooth gave it.
    static func attributeFailure(_ error: any Error) -> any Error {
        reportsStalePairing(error) ? BLETransportError.stalePairing : error
    }

    /// Drops the link after a CoreBluetooth error, and names a stale pairing when it is one.
    func teardown(after error: (any Error)?, otherwise fallback: String?) {
        if Self.reportsStalePairing(error) {
            teardown(reason: nil, failure: .stalePairing)
        } else {
            teardown(reason: error?.localizedDescription ?? fallback)
        }
    }
}
