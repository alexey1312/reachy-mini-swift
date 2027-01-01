import Foundation

/// Lending the robot to another client of central, and taking it back
/// (`docs/adr/0006-js-apps.md`, decision 3).
///
/// Central admits one session for each robot, and a hosted web app opens its own.
/// So this session ends before the page loads and comes back after the page lets go.
/// In between, the phase is `.lent`: the identity is known and no client is attached.
///
/// **Nothing dials a lent robot.** Every way in refuses it (`connect(to:)`,
/// `connect(using:)`), and the candidate sweep starts from `.idle` alone. Over the
/// LAN the daemon would admit such a connection, and the robot would then have two
/// sources of commands. `takeBack(using:)` is the one way back.
///
/// **The phase stays `.lent` until the attempt ends.** The handshake and the
/// readiness check are not written to it, so the shell stays on screen. An attempt
/// that stops writes the same terminal step as any other, and the gate shows it.
public extension RobotSession {
    /// Whether another client holds the robot with this session's agreement.
    var isLent: Bool {
        if case .lent = phase {
            true
        } else {
            false
        }
    }

    /// Ends this session and keeps the robot's identity. Only a connected relay
    /// session has anything to end: over the LAN this session and a web app's own
    /// one live beside each other.
    ///
    /// Unlike `disconnect()`, it keeps the widget's reading and the permission to
    /// connect automatically: nobody let go of this robot.
    @discardableResult
    func lend() -> Bool {
        guard isRemote, case let .connected(identity) = phase else { return false }
        connectionAttemptID = UUID()
        resetConnectionState()
        robotError = nil
        phase = .lent(identity)
        return true
    }

    /// Connects to the lent robot again, over a transport built for it. Answers
    /// whether the session is connected. When it is not, the phase is a terminal
    /// step of the gate.
    @discardableResult
    func takeBack(using client: any RobotAPIClient) async -> Bool {
        guard case let .lent(identity) = phase else { return false }
        let attemptID = beginAttempt(over: .remote)
        phase = .lent(identity)
        return await settle(client: client, link: .remote, attemptID: attemptID, automatically: false)
    }

    /// Ends the loan with no robot to dial: central did not list it in time. The
    /// gate shows `message`, the same way it shows a refused connection.
    func failToTakeBack(_ message: String) {
        guard isLent else { return }
        connectionAttemptID = UUID()
        resetConnectionState()
        robotError = message
        link = .remote
        phase = .connecting(.failed(.connect, message: message))
    }
}

extension RobotSession {
    /// The step between a handshake and a robot that is ready. Not for a lent one: it
    /// is taken back behind the shell, and a connecting phase would bring the gate up.
    func showReadinessCheck(of identity: RobotIdentity) {
        guard !isLent else { return }
        phase = .connecting(.checkingBackend(identity))
    }
}
