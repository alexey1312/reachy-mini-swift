import Foundation
import ReachyKit

/// How the update step reads the robot over the network. A file of its own because
/// `OnboardingUpdateModel.swift` is near SwiftLint's length limit.
extension OnboardingUpdateModel {
    /// The same handshake that a connect makes, so the version is the one the gate reads.
    nonisolated static let handshakeProbe: Probe = { address in
        guard let connection = try? RobotConnection(address: address),
              let handshake = try? await connection.handshake()
        else { return nil }
        return RobotVersionReading(
            hardwareID: handshake.identity.hardwareID,
            version: handshake.identity.daemonVersion
        )
    }

    /// Whether two spellings name one release. `UPDATE_CHECK` reads the version through the
    /// daemon's semver conversion (`1.15.1-rc.1`), and the handshake reads the package's own
    /// (`1.15.1rc1`), so a plain comparison sees an update that did not happen.
    static func isSameRelease(_ lhs: String, _ rhs: String) -> Bool {
        semver(lhs) == semver(rhs)
    }

    /// The daemon's own `_semver_version`: a PEP 440 pre-release suffix becomes a semver one.
    private static func semver(_ version: String) -> String {
        guard let pep440 = try? Regex(#"(\d+\.\d+\.\d+)\.?(a|b|c|rc|alpha|beta|dev)\.?(\d+)"#),
              let match = version.wholeMatch(of: pep440),
              let base = match.output[1].substring,
              let kind = match.output[2].substring,
              let number = match.output[3].substring
        else { return version }
        return "\(base)-\(kind).\(number)"
    }
}
