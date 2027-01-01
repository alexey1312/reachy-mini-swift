import Foundation
import ReachyDesign
import ReachyKit

/// The three things a web app needs before it can reach the robot: an account, a
/// robot linked to it, and that robot's remote access (ADR 0006, decision 2).
///
/// A value built from readings, so that the card shows all three at once and the one
/// action is a function of them. A reading that nobody has is `unknown` and blocks
/// nothing: the open itself then says what went wrong.
struct JSAppsAccess: Equatable {
    enum Account: Equatable {
        case signedIn, signedOut
    }

    enum RobotLink: Equatable {
        case linked, notLinked, otherAccount, unknown
    }

    enum RemoteAccess: Equatable {
        case on, offline
        /// A wired unit, a simulator, or a robot with no hardware id: central cannot
        /// name it, so no action brings it there.
        case unavailable
        case unknown
    }

    /// The one thing to do next, in the order that the steps depend on each other.
    enum Missing: Equatable {
        case account, robotLink, remoteAccess
        case nothingToDo
    }

    var account = Account.signedIn
    var robotLink = RobotLink.linked
    var remoteAccess = RemoteAccess.on

    var missing: Missing? {
        if account == .signedOut { return .account }
        switch robotLink {
        case .notLinked, .otherAccount: return .robotLink
        case .linked, .unknown: break
        }
        switch remoteAccess {
        case .offline: return .remoteAccess
        case .unavailable: return .nothingToDo
        case .on, .unknown: return nil
        }
    }

    /// Built from what the robot says about itself. `nil` is a question the robot did
    /// not answer. `username` is `nil` while nobody is signed in.
    init(
        username: String?,
        hasHardwareID: Bool,
        robotAccount: HFAuthStatus?,
        relay: RelayStatus?
    ) {
        account = username == nil ? .signedOut : .signedIn
        robotLink = Self.link(robotAccount, username: username)
        remoteAccess = Self.remoteAccess(relay, hasHardwareID: hasHardwareID)
    }

    /// The memberwise form, for a preview and for a session over the relay: that
    /// session is the proof of all three.
    init(account: Account = .signedIn, robotLink: RobotLink = .linked, remoteAccess: RemoteAccess = .on) {
        self.account = account
        self.robotLink = robotLink
        self.remoteAccess = remoteAccess
    }

    private static func link(_ status: HFAuthStatus?, username: String?) -> RobotLink {
        guard let status else { return .unknown }
        guard status.isLoggedIn else { return .notLinked }
        guard let owner = status.username, let username, owner != username else { return .linked }
        return .otherAccount
    }

    private static func remoteAccess(_ relay: RelayStatus?, hasHardwareID: Bool) -> RemoteAccess {
        guard hasHardwareID else { return .unavailable }
        guard let relay else { return .unknown }
        if relay.isConnected { return .on }
        return relay.state == .unavailable ? .unavailable : .offline
    }
}

extension JSAppsAccess {
    var accountCaption: LocalizedStringResource {
        switch account {
        case .signedIn: .reachy("Signed in")
        case .signedOut: .reachy("Not signed in")
        }
    }

    var robotLinkCaption: LocalizedStringResource {
        switch robotLink {
        case .linked: .reachy("Linked")
        case .notLinked: .reachy("Not linked to your account")
        case .otherAccount: .reachy("Linked to another account")
        case .unknown: .reachy("Not known yet")
        }
    }

    var remoteAccessCaption: LocalizedStringResource {
        switch remoteAccess {
        case .on: .reachy("On")
        case .offline: .reachy("Reachy is offline on Hugging Face")
        case .unavailable: .reachy("This robot has no remote access")
        case .unknown: .reachy("Not known yet")
        }
    }
}
