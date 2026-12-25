import Foundation

/// The Wi-Fi join, which onboarding and the recovery console share. A file of its own
/// because `BLELink.swift` is near SwiftLint's length limit.
public extension BLELink {
    /// Seals the password, hands it over, and waits for the robot to report itself on
    /// the network. Throwing here means the robot refused the payload; a robot that
    /// simply never joined comes back as `.gaveUp`.
    ///
    /// The same join serves a robot that is already on a network and moves to another.
    /// For that robot the wait checks the network by name, and it does not believe the
    /// address the robot had before until the status characteristic has refreshed.
    func join(ssid: String, password: String) async throws -> WiFiJoinOutcome {
        guard let verifiedPIN else { throw BLECommandError.notAuthenticated }
        let link = endedLinks
        // Read before the robot moves: this is the address a stale characteristic shows.
        let before = try? await provisioning.networkStatus()
        let outcome: WiFiJoinOutcome
        do {
            // The read above can outlive the link, and the password is for this robot only.
            try requireLink(link)
            try await WiFiProvisioning.join(
                ssid: ssid,
                password: password,
                pin: verifiedPIN,
                using: provisioning
            )
            outcome = try await awaitJoin(
                of: WiFiJoinTarget(
                    ssid: ssid,
                    previousAddress: before?.lanAddress,
                    statusRefresh: configuration.statusRefresh
                ),
                onLink: link
            )
        } catch {
            // The caller reports the failure. A stale pairing also changes the screen, and
            // a PIN session that ran out asks for the code again (`note`).
            if !(error is CancellationError) {
                note(error)
            }
            throw error
        }
        switch outcome {
        case let .joined(status, address):
            networkStatus = status
            // From the same read that ended the wait, and what the handoff aims the LAN
            // client at. Nil replaces the hotspot's address, which the robot has left.
            robotAddress = address
        case let .gaveUp(last):
            networkStatus = last ?? networkStatus
            // A failed join removes the network from the robot (`remove_connection`), so
            // the password it kept is gone too, and the next try needs one.
            savedNetworks?.removeAll { $0 == ssid }
        }
        // A join saves the network, and a failed one removes it, so the robot's own list
        // replaces the old one when a reading of this join carried it. Not `networkStatus`:
        // with no reading it is still the status from before the join, which lists the
        // network a failed join removed. And only inside the PIN session, like every read.
        let reading: WiFiStatus? = switch outcome {
        case let .joined(status, _): status
        case let .gaveUp(last): last
        }
        if verifiedPIN != nil, let known = reading?.known {
            savedNetworks = known
        }
        return outcome
    }
}
