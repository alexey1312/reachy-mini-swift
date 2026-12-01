import Foundation
import Observation
import ReachyDesign
import ReachyKit

/// What a robot's daemon answers over the network: the version that its handshake reads,
/// and the hardware id that says which robot answered.
struct RobotVersionReading: Equatable, Sendable {
    var hardwareID: String?
    var version: String?
}

/// The update step of the first setup, over Bluetooth.
///
/// A robot from the factory can run daemon 1.8.x, which is below this app's floor, so the
/// connect gate refuses it once it is on the network. The update needs the internet, so the
/// step comes straight after the robot joined a network, while the Bluetooth link is still
/// up: check, offer (or require), start, and follow the job with `UPDATE_INFO`.
///
/// **Bluetooth cannot confirm the end.** The update ends with a restart of the daemon, which
/// takes the job register with it, and the new daemon's startup check replaces the Bluetooth
/// service when its file changed and restarts that service too — so the link drops. The
/// version that the HTTP handshake reads afterwards is what says the update worked.
///
/// The states are `SystemUpdateModel.State`, so the rows are `SystemUpdateCaption`'s and the
/// three surfaces say the same thing.
@MainActor
@Observable
final class OnboardingUpdateModel {
    struct Configuration: Sendable {
        /// How often `UPDATE_INFO` is sent while the robot installs.
        var pollInterval: Duration = .seconds(5)
        /// How long the install may take before the network decides. A real update takes
        /// 10 to 20 minutes.
        var installBudget: Duration = .seconds(30 * 60)
        var confirmInterval: Duration = .seconds(5)
        /// The first start after an update runs the daemon's full startup checks before
        /// the API answers, so the restart takes minutes, not seconds.
        var confirmBudget: Duration = .seconds(10 * 60)
    }

    /// How many `daemonGone` readings in a row count as a restart. A daemon that restarts
    /// after an update is gone for minutes, while one reply can come from a daemon that the
    /// Bluetooth service could not reach once.
    static let readingsForARestart = 3
    /// How many errors in a row from a robot that still answers end the follow. The step
    /// then shows the robot's own words, where it would otherwise spin for the whole budget.
    static let errorsBeforeGivingUp = 3

    /// Reads the daemon's version over the network. A closure, so that a test needs no
    /// HTTP server and a preview reaches no network.
    typealias Probe = @Sendable (RobotAddress) async -> RobotVersionReading?

    private(set) var state: SystemUpdateModel.State = .idle
    /// The version the check read, before any update.
    private(set) var installed: String?
    /// The newest installer line from `UPDATE_INFO`. The robot cuts it to fit one
    /// notification, so it can end early.
    private(set) var lastLine: String?
    /// The robot echoed `UPDATE_CHECK`: its Bluetooth service has no update commands.
    private(set) var isUnsupported = false

    let link: BLELink
    private let probe: Probe
    private let preRelease: @MainActor () -> Bool
    private let configuration: Configuration
    /// Whether the robot answered the pre-release question, so the install asks the same.
    private var channel = false
    private var work: Task<Void, Never>?

    /// - Parameter preRelease: the app-wide choice that Settings and the update gate keep
    ///   under `update.preRelease`. A robot from before 1.10.0 echoes `PRE`, and then it
    ///   gets the stable question.
    init(
        link: BLELink,
        probe: Probe? = nil,
        preRelease: (@MainActor () -> Bool)? = nil,
        configuration: Configuration = .init()
    ) {
        self.link = link
        self.probe = probe ?? Self.handshakeProbe
        self.preRelease = preRelease ?? { UserDefaults.standard.bool(forKey: "update.preRelease") }
        self.configuration = configuration
    }

    /// The robot runs a version older than this app accepts. Then the update is not an
    /// offer, and the step does not offer to skip it while it can run.
    var isRequired: Bool {
        DaemonCompatibilityPolicy.isKnownOlder(than: DaemonCompatibilityPolicy.minimumVersion, reported: installed)
    }

    var purpose: SystemUpdateCaption.Purpose {
        isRequired ? .required : .offered
    }

    var isBusy: Bool {
        switch state {
        case .checking, .installing, .restarting: true
        default: false
        }
    }

    /// Nothing for the step to show: the robot has no update commands, or it is up to
    /// date and new enough.
    var hasNothingToOffer: Bool {
        if isUnsupported {
            return true
        }
        if case .upToDate = state {
            return !isRequired
        }
        return false
    }

    /// The reader may leave without the update. Not while the update runs, and not while
    /// a required update can run: then the update is the point of the step.
    var canSkip: Bool {
        guard !isBusy else { return false }
        switch state {
        case .available: return !isRequired
        case .finished: return false
        default: return true
        }
    }

    func check() async {
        let task = Task { await performCheck() }
        replaceWork(with: task)
        await task.value
    }

    /// Runs to a terminal state, or to the cancel.
    func install() async {
        guard case let .available(current, _) = state else { return }
        // Before the task starts, so that a second tap finds the install already running
        // and sends no second `UPDATE_START`.
        state = .installing
        lastLine = nil
        let task = Task { await performInstall(from: current) }
        replaceWork(with: task)
        await task.value
    }

    /// The flow went away. A cancelled step keeps its state: leaving is not a failure.
    func cancel() {
        work?.cancel()
        work = nil
    }

    private func replaceWork(with task: Task<Void, Never>) {
        work?.cancel()
        work = task
    }

    private func performCheck() async {
        state = .checking
        lastLine = nil
        isUnsupported = false
        do {
            guard let result = try await link.checkForUpdate(preRelease: preRelease()) else {
                isUnsupported = true
                state = .idle
                return
            }
            channel = result.preRelease
            installed = result.availability.currentVersion
            state = switch result.availability {
            case let .upToDate(current): .upToDate(current: current)
            case let .robotOffline(current): .robotOffline(current: current)
            case let .available(current, latest): .available(current: current, latest: latest)
            }
        } catch {
            fail(on: error)
        }
    }

    private func performInstall(from current: String) async {
        let jobID: String
        do {
            jobID = try await link.startUpdate(preRelease: channel)
        } catch {
            fail(on: error)
            return
        }
        let installDeadline = ContinuousClock.now + configuration.installBudget
        let confirmBudget = configuration.confirmBudget
        switch await follow(jobID, until: installDeadline) {
        case .over:
            return
        case .restarted:
            await confirm(from: current, restartSeen: true, until: .now + confirmBudget)
        case .done:
            await confirm(from: current, restartSeen: false, until: .now + confirmBudget)
        // A link that dropped early leaves the robot the rest of its install budget.
        case .linkLost:
            await confirm(from: current, restartSeen: false, until: max(installDeadline, .now) + confirmBudget)
        }
    }

    /// How following the job ended.
    private enum FollowEnding {
        /// Bluetooth saw the daemon go: the same version afterwards is a final answer.
        case restarted
        /// The job is done, or the install budget ran out: the restart is on its way.
        case done
        /// The link dropped. The robot can still be installing.
        case linkLost
        /// The job failed, or the step went away: the run is over here.
        case over
    }

    /// Follows the job until the daemon goes, the job ends, or the link drops.
    private func follow(_ jobID: String, until deadline: ContinuousClock.Instant) async -> FollowEnding {
        var goneReadings = 0
        var errors = 0
        while ContinuousClock.now < deadline {
            guard !Task.isCancelled else { return .over }
            do {
                let reading = try await link.updateProgress(jobID: jobID)
                errors = 0
                goneReadings = reading == .daemonGone ? goneReadings + 1 : 0
                if goneReadings >= Self.readingsForARestart {
                    return .restarted
                }
                if let ending = ending(after: reading) {
                    return ending
                }
            } catch {
                // The link dropped: the Bluetooth service restarted, or the phone is out of
                // range. Either way the network is what can still answer.
                if linkIsLost(after: error) {
                    return .linkLost
                }
                errors = error is BLECommandError ? errors + 1 : 0
                if errors >= Self.errorsBeforeGivingUp {
                    fail(on: error)
                    return .over
                }
            }
            do {
                try await Task.sleep(for: configuration.pollInterval)
            } catch {
                return .over
            }
        }
        return .done
    }

    /// The ending that one job reading gives, or nil to go on following.
    private func ending(after reading: BLEUpdateJobReading) -> FollowEnding? {
        guard case let .job(status, _, line) = reading else { return nil }
        lastLine = line ?? lastLine
        switch status {
        case .failed:
            state = .failed(SystemUpdateModel.reportedFailure)
            return .over
        // The restart is on its way, and the old daemon can still answer for a moment, so
        // its version does not count yet.
        case .done:
            return .done
        case .pending, .inProgress, .unknown:
            return nil
        }
    }

    /// A reply that did not come is one more poll; a link that is gone is the end of them.
    private func linkIsLost(after error: any Error) -> Bool {
        if link.phase != .connected {
            return true
        }
        guard let transportError = error as? BLETransportError else { return false }
        return transportError != .timedOut
    }

    /// Waits until the daemon answers over the network with a version other than the one
    /// it had. When Bluetooth saw the daemon go, the same version is a final answer: the
    /// daemon restarted on it. When it did not, the old daemon may still be installing.
    private func confirm(from previous: String, restartSeen: Bool, until deadline: ContinuousClock.Instant) async {
        state = .restarting
        var answered: String?
        while ContinuousClock.now < deadline {
            guard !Task.isCancelled else { return }
            if let version = await networkVersion() {
                answered = version
                if !Self.isSameRelease(version, previous) {
                    state = .finished(version: version)
                    return
                }
                if restartSeen {
                    state = .failed(SystemUpdateModel.stillReports(version))
                    return
                }
            }
            do {
                try await Task.sleep(for: configuration.confirmInterval)
            } catch {
                return
            }
        }
        state = .failed(answered.map(SystemUpdateModel.stillReports) ?? Self.unreachable)
    }

    /// The address the robot reported after its join, then the name every robot answers
    /// to. Another robot can answer at either, so a reading whose hardware id is not the
    /// one this link read is passed over (rule 4), and so is a reading with none: a
    /// daemon that does not say which robot it is cannot confirm this robot's update.
    private func networkVersion() async -> String? {
        var addresses: [RobotAddress] = []
        if let joined = link.robotAddress.flatMap(RobotAddress.init(parsing:)) {
            addresses.append(joined)
        }
        let byName = RobotAddress(host: "reachy-mini.local")
        if !addresses.contains(byName) {
            addresses.append(byName)
        }
        for address in addresses {
            guard let reading = await probe(address), let version = reading.version else { continue }
            // Over Bluetooth a robot with no hardware id reads `unknown`, and over the
            // network it reads none. Then there is nothing to compare.
            if let expected = link.hardwareID, expected != "unknown", reading.hardwareID != expected {
                continue
            }
            return version
        }
        return nil
    }

    private func fail(on error: any Error) {
        guard !Task.isCancelled else { return }
        state = .failed((error as? any LocalizedError)?.errorDescription ?? error.localizedDescription)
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

    private static var unreachable: String {
        String(
            localized: .reachy(
                // swiftlint:disable:next line_length
                "The app could not reach the robot over the network, so it cannot confirm the update. Make sure that this phone is on the same network as the robot."
            )
        )
    }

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
}

#if DEBUG
    extension OnboardingUpdateModel {
        /// One update parked on one state. The probe reads nothing and the link is inert,
        /// so a preview reaches neither the network nor a radio.
        static func preview(
            state: SystemUpdateModel.State,
            installed: String? = nil,
            lastLine: String? = nil,
            link: BLELink? = nil
        ) -> OnboardingUpdateModel {
            let model = OnboardingUpdateModel(
                link: link ?? .preview(),
                probe: { _ in nil },
                preRelease: { false }
            )
            model.state = state
            model.installed = installed
            model.lastLine = lastLine
            return model
        }
    }
#endif
