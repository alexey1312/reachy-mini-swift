import Foundation
import Network

/// Where an app serves its own page: on the LAN from the session's address, and over the
/// relay from an address the robot names, once the robot proved that it is there.
public extension RobotSession {
    /// Where an app serves its **own** settings page, on the port it declared and
    /// the host this session is connected to.
    ///
    /// The daemon carries none of this: there is no route anywhere in the API for
    /// an app's own configuration, only `extra["custom_app_url"]` naming the port
    /// the app binds. So the settings a user is looking for are a page the app
    /// renders itself — the conversation app logs `Serving settings UI from
    /// …/static` as it comes up — and reaching them means dialling that port.
    ///
    /// The app supplies the port and the path, and the session supplies the host,
    /// never the other way round; see ``RobotApp/customAppPort``.
    ///
    /// Nil in four cases, all of them meaning "do not offer this":
    /// - the daemon reported no port. It scrapes that literal out of the app's
    ///   `main.py`, so its absence is the one signal available that an app serves
    ///   no page of its own. A link to a port nothing listens on is worse than no
    ///   link, which is why this does **not** fall back to 7860 the way
    ///   ``ConversationRPCClient`` does — that one is a background stream nobody
    ///   sees fail.
    /// - the app bound its page to loopback, so only the robot itself can open it.
    /// - a remote session, which has no LAN address to dial. The page is served by
    ///   the app process on the robot's own network and the relay does not carry
    ///   it. ``relayedAppPage(for:identify:)`` is that session's way to it.
    /// - the app is not running. The process serving the page is the process that
    ///   died, so a crashed app takes its own settings down with it — including
    ///   the ones whose misconfiguration crashed it. Callers check the state; this
    ///   only knows about addresses.
    func appSettingsURL(for app: RobotApp) -> URL? {
        guard let address else { return nil }
        return app.page(at: address.host)
    }

    /// Whether a relay session can look for the app's page on this device's network.
    ///
    /// The hardware id is part of the answer: an address proves nothing about which robot
    /// is there (project rule 4), and a robot that reports none cannot be told from
    /// another one.
    func offersRelayedAppPage(for app: RobotApp) -> Bool {
        relayedHardwareID != nil && !relayedAppPageCandidates(for: app).isEmpty
    }

    /// The app's page as this device reaches it while the session goes over the relay, or
    /// nil when the device is not on the robot's network.
    ///
    /// **The address from the robot is a hint, not a proof.** `192.168.1.95` on the
    /// network of a café is somebody else's device, and it must not get a page on screen
    /// under this robot's name. So the daemon at each candidate is asked for its hardware
    /// id first, and only this robot's own counts.
    ///
    /// Call it for a tap and not for a screen that appears: the first request to a local
    /// address can make iOS ask for the Local Network permission.
    func relayedAppPage(
        for app: RobotApp,
        identify: @escaping @Sendable (RobotAddress) async -> String? = { await RobotReachability.hardwareID(at: $0) }
    ) async -> URL? {
        guard let robot = relayedHardwareID else { return nil }
        let candidates = relayedAppPageCandidates(for: app)
        // Asked together, because a host that is not there costs its whole timeout.
        let answers = await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask { await (index, identify(RobotAddress(host: candidate.host)) == robot) }
            }
            var answers = [Bool](repeating: false, count: candidates.count)
            for await (index, isRobot) in group {
                answers[index] = isRobot
            }
            return answers
        }
        return zip(candidates, answers).first { $0.1 }?.0.url
    }
}

extension RobotSession {
    /// Nil for a LAN session, and for a robot that reports no id: an empty id would match
    /// every other robot without one.
    private var relayedHardwareID: String? {
        guard isRemote, let id = connectedIdentity?.hardwareID, !id.isEmpty else { return nil }
        return id
    }

    struct AppPageCandidate: Equatable, Sendable {
        let host: String
        let url: URL
    }

    /// Best first: the address the robot reads off its own Wi-Fi (daemon 1.16.0), then the
    /// name every robot answers to, which serves the daemons before it.
    func relayedAppPageCandidates(for app: RobotApp) -> [AppPageCandidate] {
        var candidates: [AppPageCandidate] = []
        if let text = app.card.customAppLANURL,
           let components = URLComponents(string: text),
           components.scheme == "http", components.port != nil,
           let host = components.host.map(LocalHost.bare), LocalHost.isOnLocalNetwork(host),
           let url = components.url
        {
            candidates.append(AppPageCandidate(host: host, url: url))
        }
        let name = "reachy-mini.local"
        if let url = app.page(at: name), candidates.first?.host != name {
            candidates.append(AppPageCandidate(host: name, url: url))
        }
        return candidates
    }
}

private extension RobotApp {
    /// The page the app declared, as a client reaches it at `host`.
    func page(at host: String) -> URL? {
        guard let declared = card.customAppURL.flatMap({ URLComponents(string: $0) }),
              let port = declared.port,
              let bound = declared.host, !LocalHost.isLoopback(LocalHost.bare(bound)),
              let root = RobotAddress(host: host, port: port).httpURL(path: "/"),
              var components = URLComponents(url: root, resolvingAgainstBaseURL: false)
        else { return nil }
        if !declared.percentEncodedPath.isEmpty {
            components.percentEncodedPath = declared.percentEncodedPath
        }
        components.percentEncodedQuery = declared.percentEncodedQuery
        return components.url
    }
}

/// What a host literal says about where it is.
enum LocalHost {
    /// `URLComponents` keeps the brackets of an IPv6 literal.
    static func bare(_ host: String) -> String {
        host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
    }

    /// The daemon's own three (`_LOOPBACK_HOSTS`), and the rest of 127.0.0.0/8.
    static func isLoopback(_ host: String) -> Bool {
        host == "localhost" || IPv4Address(host)?.isLoopback == true || IPv6Address(host)?.isLoopback == true
    }

    /// A `.local` name, or a private or link-local address. A public address, a VPN's
    /// shared range and any other name are not on this device's own network.
    static func isOnLocalNetwork(_ host: String) -> Bool {
        if host.hasSuffix(".local") {
            return true
        }
        if let address = IPv4Address(host) {
            let bytes = [UInt8](address.rawValue)
            return switch (bytes[0], bytes[1]) {
            case (10, _), (172, 16 ... 31), (192, 168), (169, 254): true
            default: false
            }
        }
        guard let address = IPv6Address(host) else { return false }
        // fc00::/7
        return address.isLinkLocal || address.rawValue.first.map { $0 & 0xFE == 0xFC } == true
    }
}
