import Foundation
import ReachyJSON

/// What `UPDATE_CHECK` answered, and on which channel.
public struct BLEUpdateCheck: Equatable, Sendable {
    public let availability: DaemonUpdateAvailability
    /// Whether the robot answered the pre-release question. False when it was asked the
    /// stable one, and when it echoed `PRE` back: a robot from before 1.10.0 knows only
    /// the stable channel, so the install that follows must not ask for the other one.
    public let preRelease: Bool

    public init(availability: DaemonUpdateAvailability, preRelease: Bool) {
        self.availability = availability
        self.preRelease = preRelease
    }
}

/// One `UPDATE_INFO` reading.
public enum BLEUpdateJobReading: Equatable, Sendable {
    /// The daemon's job register answered. `lastLine` is the newest installer line, cut by
    /// the robot so that the whole reply fits one notification.
    case job(status: DaemonJob.Status, lines: Int, lastLine: String?)
    /// The daemon did not answer, or it does not know the job. A successful update ends
    /// with `systemctl restart reachy-mini-daemon`, and the restart takes the in-memory
    /// register with it, so this is how a success looks from here — and also how a daemon
    /// that went down for another reason looks. Only the version that the daemon reports
    /// over the network afterwards tells the two apart.
    case daemonGone
}

/// The robot's own software update over Bluetooth: `UPDATE_CHECK`, `UPDATE_START` and
/// `UPDATE_INFO`, which the Bluetooth service proxies to the daemon's `/update/*` routes.
///
/// It is for a robot that the network path refuses: a factory robot on daemon 1.8.x is
/// below this app's floor, and the update needs the internet, so it runs right after the
/// robot joined a network over this same link. The Bluetooth service has had all three
/// commands since 1.8.2, and `PRE` since 1.10.0.
///
/// An update outlasts the robot's 300 s PIN session, and the three commands need it. So a
/// command that the robot refuses for a session that ran out opens the session again with
/// the code entered on this link, and is sent once more. The code never outlives the link:
/// a drop clears it, and the robot drops its session on a drop too.
public extension BLELink {
    /// Asks the robot whether its daemon has a newer release.
    ///
    /// Asks the pre-release question only when `preRelease` is true, and asks the stable
    /// one when the robot echoes `PRE` back. Nil when the robot echoes the stable command
    /// too: that Bluetooth service has no update commands at all.
    func checkForUpdate(preRelease: Bool) async throws -> BLEUpdateCheck? {
        var reply = try await sendRenewingSession(.updateCheck(preRelease: preRelease))
        var answered = preRelease
        if preRelease, case .echo = reply {
            answered = false
            reply = try await sendRenewingSession(.updateCheck(preRelease: false))
        }
        if case .echo = reply {
            return nil
        }
        let availability = try BLEUpdateReply.availability(in: reply.value())
        return BLEUpdateCheck(availability: availability, preRelease: answered)
    }

    /// Starts the update and returns the daemon's job id. The robot answers at once; the
    /// install itself runs for minutes after that.
    func startUpdate(preRelease: Bool) async throws -> String {
        var reply = try await sendRenewingSession(.updateStart(preRelease: preRelease))
        if preRelease, case .echo = reply {
            reply = try await sendRenewingSession(.updateStart(preRelease: false))
        }
        return try BLEUpdateReply.jobID(in: reply.value())
    }

    /// One reading of the job. Never a success signal: see `BLEUpdateJobReading.daemonGone`.
    func updateProgress(jobID: String) async throws -> BLEUpdateJobReading {
        let reply = try await sendRenewingSession(.updateInfo(jobID: jobID))
        switch reply {
        case .failure(.daemonUnreachable), .failure(.unknownJob):
            return .daemonGone
        default:
            return try BLEUpdateReply.job(in: reply.value())
        }
    }
}

extension BLELink {
    /// Sends a command that needs the PIN session, and opens the session again once if the
    /// robot says that it ran out. Without a code on this link the refusal goes back to
    /// the caller, and the local mirror follows the robot.
    func sendRenewingSession(_ command: BLECommand) async throws -> BLEReply {
        let reply = try await pump.send(command)
        guard reply == .failure(.notAuthenticated) else { return reply }
        guard let code = verifiedPIN else {
            pin.invalidate()
            return reply
        }
        _ = try await pump.send(.authenticate(pin: code)).value()
        pin.authenticated()
        return try await pump.send(command)
    }
}

/// Reads the three update replies. They are JSON or `OK:` text that the robot builds from
/// the daemon's answer, and every field can be missing or `null` when the daemon's answer
/// was not what the Bluetooth service expected.
enum BLEUpdateReply {
    /// `{"available": bool, "current": str, "latest": str}` (`_update_check`).
    private struct Check: Decodable {
        let available: Bool?
        let current: String?
        let latest: String?
    }

    /// `{"status": str, "lines": int, "last": str}` (`_update_info`). The robot trims
    /// `last` until the whole reply is at most 180 bytes.
    private struct Info: Decodable {
        let status: DaemonJob.Status?
        let lines: Int?
        let last: String?
    }

    static let unreadable = BLECommandError.other("The robot sent an update reply that this app could not read.")

    /// The same reading as the daemon's own route (`DaemonUpdateAvailability.Response`):
    /// `"unknown"` as the latest version means the robot could not reach PyPI.
    static func availability(in text: String) throws -> DaemonUpdateAvailability {
        guard let check = try? JSONCodec.daemon.decode(Check.self, from: Data(text.utf8)),
              let current = check.current, !current.isEmpty
        else { throw unreadable }
        if check.latest == "unknown" {
            return .robotOffline(current: current)
        }
        guard check.available == true else { return .upToDate(current: current) }
        // An offer with no version is not "up to date": that would skip an update the robot
        // offers. The daemon's own route cannot decode without the version either.
        guard let latest = check.latest, !latest.isEmpty else { throw unreadable }
        return .available(current: current, latest: latest)
    }

    /// `OK: Update started <job_id>`, of which the pump hands over the text after `OK: `.
    static func jobID(in text: String) throws -> String {
        let prefix = "Update started "
        guard text.hasPrefix(prefix) else { throw unreadable }
        let jobID = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !jobID.isEmpty else { throw unreadable }
        return jobID
    }

    /// A reply cut by a link smaller than the robot's budget keeps its status, which comes
    /// first, and loses the line count and the line.
    static func job(in text: String) throws -> BLEUpdateJobReading {
        if let info = try? JSONCodec.daemon.decode(Info.self, from: Data(text.utf8)), let status = info.status {
            let line = info.last?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .job(status: status, lines: info.lines ?? 0, lastLine: line?.isEmpty == false ? line : nil)
        }
        guard let status = salvagedStatus(in: text) else { throw unreadable }
        return .job(status: status, lines: 0, lastLine: nil)
    }

    private static func salvagedStatus(in text: String) -> DaemonJob.Status? {
        guard text.hasPrefix("{"), let start = text.range(of: #""status":""#)?.upperBound else { return nil }
        let rest = text[start...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let quoted = Data("\"\(rest[..<end])\"".utf8)
        return try? JSONCodec.daemon.decode(DaemonJob.Status.self, from: quoted)
    }
}
