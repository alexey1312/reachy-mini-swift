import Foundation
import ReachyDesign
import ReachyKit

/// Which of this account's robots central can see right now, and which it saw before.
///
/// Central's list is the online signal: central sweeps a peer whose lease lapsed,
/// so a robot that is off is absent from it. This device remembers every robot
/// central listed with a hardware id (`RelayRobotStore`, per account), and a
/// remembered robot that central does not list is shown greyed out, as offline,
/// with the date central last listed it. A robot with no hardware id cannot be
/// told apart from the next one, so it is never remembered (rule 4).
@MainActor
@Observable
public final class YourReachiesModel {
    /// `Sendable` explicitly: nested in a `@MainActor` type it would inherit that
    /// isolation, and the preview listing carries one across to a task.
    public enum State: Equatable, Sendable {
        /// No Hugging Face account, so there is nothing to ask central with.
        case signedOut
        case loading
        /// Central answered: nothing of this account's is online, and this device
        /// remembers none of its robots.
        case empty
        /// What central lists, and the remembered robots it does not list. Never both
        /// empty — that is `.empty`.
        case listed([CentralRobot], offline: [RelayRobotRecord] = [])
        /// The token was refused. Retrying spends a round trip to be refused
        /// again; only a fresh sign-in changes anything.
        case needsSignIn
        case failed(String)
    }

    public private(set) var state: State = .signedOut
    /// Set when a refresh failed over a list that is still on screen. The robots
    /// did not go away — the request did — so the list stays and this explains
    /// why it did not change.
    public private(set) var lastRefreshError: String?

    /// Changes whenever the Hugging Face session changes, so a presented screen
    /// restarts the load that belongs to the new account.
    private(set) var accountGeneration = 0

    private let listing: any CentralRobotListing
    private let isSignedIn: @MainActor () -> Bool
    /// The Hugging Face account the remembered robots belong to. `nil` or empty
    /// remembers nothing: robots of an account this model cannot name could appear
    /// under the next account.
    private let account: @MainActor () -> String?
    private let memory: RelayRobotStore?
    private let now: @MainActor () -> Date
    private var attemptedLoad = false
    /// Which request is allowed to write back, and whether one is running.
    ///
    /// Two are easy to have in flight at once — the screen's `.task` and a
    /// pull-to-refresh land on the same model — and central answers them in
    /// whatever order it likes. Without this the *older* answer wins simply by
    /// arriving second, which is how a list of robots turns into "none online" a
    /// moment after it appeared. Same rule as `RobotSession.connectionAttemptID`: a
    /// superseded request never writes back. An account change bumps it too, so an
    /// answer that lands afterwards cannot repopulate a list the account no longer
    /// owns.
    ///
    /// Named for the newest rather than shadowed by a local of the same name inside
    /// `fetch`: `self.` would be load-bearing there, and swiftformat's
    /// `redundantSelf` is exactly the kind of rule that decides otherwise.
    private var latestAttempt = 0
    private var isFetching = false

    public init(
        listing: any CentralRobotListing,
        isSignedIn: @escaping @MainActor () -> Bool,
        account: @escaping @MainActor () -> String? = { nil },
        memory: RelayRobotStore? = nil,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.listing = listing
        self.isSignedIn = isSignedIn
        self.account = account
        self.memory = memory
        self.now = now
    }

    /// Drops account-scoped data before another Hugging Face session can see it.
    /// Incrementing the generation also restarts a presented screen's load.
    func accountChanged() {
        latestAttempt += 1
        isFetching = false
        state = .signedOut
        lastRefreshError = nil
        attemptedLoad = false
        accountGeneration += 1
    }

    /// A signed-in account has pending content before `.task` gets its first turn,
    /// even though `state` has not entered `.loading` yet — which is the first frame
    /// the sheet draws, and it must not be an empty-state.
    var isContentLoading: Bool {
        isSignedIn() && !state.hasRobots && (state == .loading || !attemptedLoad)
    }

    /// The screen's own load, on presentation. A second one while the first is
    /// still in flight would spend a round trip asking central the same question.
    public func load() async {
        guard !isFetching else { return }
        await fetch(showingSpinner: !state.hasRobots)
    }

    /// Pull to refresh. Always asks — the user asked — and supersedes whatever was
    /// in flight rather than queueing behind it.
    public func refresh() async {
        await fetch(showingSpinner: !state.hasRobots)
    }

    private func fetch(showingSpinner: Bool) async {
        guard isSignedIn() else {
            latestAttempt += 1
            isFetching = false
            state = .signedOut
            lastRefreshError = nil
            attemptedLoad = false
            return
        }
        attemptedLoad = true
        if showingSpinner {
            state = .loading
        }
        // Read before the request: the answer belongs to the account that asked.
        let rememberingAs = rememberingAccount
        latestAttempt += 1
        let attempt = latestAttempt
        isFetching = true
        defer {
            if attempt == latestAttempt {
                isFetching = false
            }
        }
        do {
            let robots = try await listing.robots()
            guard attempt == latestAttempt else { return }
            show(robots, rememberingAs: rememberingAs)
            lastRefreshError = nil
        } catch {
            guard attempt == latestAttempt else { return }
            report(error)
        }
    }

    /// Removes a remembered robot. It comes back only when central lists it again.
    public func forget(_ record: RelayRobotRecord) {
        if let account = rememberingAccount {
            memory?.forget(record.hardwareID, for: account)
        }
        guard case let .listed(online, offline) = state else { return }
        let remaining = offline.filter { $0.hardwareID != record.hardwareID }
        if online.isEmpty, remaining.isEmpty {
            // `.empty` says central answered. After a failed refresh it did not, so
            // the failure replaces the list, as it does over a list with no robots.
            state = lastRefreshError.map(State.failed) ?? .empty
            lastRefreshError = nil
        } else {
            state = .listed(online, offline: remaining)
        }
    }

    /// "Offline · seen 3 days ago". A date after now reads as now: that is a clock
    /// that moved, not a robot seen in the future.
    func offlineCaption(for record: RelayRobotRecord) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        let reference = now()
        let seen = formatter.localizedString(for: min(record.lastSeen, reference), relativeTo: reference)
        return String(localized: .reachy("Offline · seen \(seen)"))
    }

    private var rememberingAccount: String? {
        guard memory != nil, let name = account(), !name.isEmpty else { return nil }
        return name
    }

    /// Records what central listed, then shows it beside the remembered robots it
    /// did not list. Without an account to remember for, only central's list shows.
    private func show(_ robots: [CentralRobot], rememberingAs account: String?) {
        var offline: [RelayRobotRecord] = []
        if let account, let memory {
            let online = Set(robots.compactMap(\.hardwareID))
            offline = memory.remember(robots, for: account, at: now()).filter { !online.contains($0.hardwareID) }
        }
        state = robots.isEmpty && offline.isEmpty ? .empty : .listed(robots, offline: offline)
    }

    /// A failure over an existing list annotates it; a failure over nothing
    /// replaces it, because there is nothing to preserve.
    ///
    /// A cancelled fetch does neither: closing the sheet mid-load is not a relay
    /// failure, and `describe` would fall through to `localizedDescription` and
    /// print the word "cancelled" over the list.
    private func report(_ error: any Error) {
        guard !RobotSession.isCancellation(error) else { return }
        if case .unauthorized = error as? CentralRelayClient.Failure {
            state = .needsSignIn
            lastRefreshError = nil
            return
        }
        let reason = Self.describe(error)
        if state.hasRobots {
            lastRefreshError = reason
        } else {
            state = .failed(reason)
        }
    }

    private static func describe(_ error: any Error) -> String {
        guard let failure = error as? CentralRelayClient.Failure else {
            return error.localizedDescription
        }
        return switch failure {
        case .noToken:
            String(localized: .reachy("Sign in to Hugging Face to see your robots."))
        case .unauthorized:
            String(localized: .reachy("Hugging Face refused this session."))
        case .rateLimited:
            // Central allows 1200 requests a minute per token, and retrying at
            // once turns a limit into a ban.
            String(localized: .reachy("Too many requests. Wait a moment before refreshing again."))
        case let .http(code):
            String(localized: .reachy("Hugging Face answered \(code)."))
        }
    }
}

public extension YourReachiesModel.State {
    var hasRobots: Bool {
        if case .listed = self {
            true
        } else {
            false
        }
    }
}

#if DEBUG
    public extension YourReachiesModel {
        /// A model parked in the given state. `YourReachiesScreen` suppresses its
        /// initial load in preview mode so the first frame is already final.
        ///
        /// `refreshFailure` is the one combination `load()` cannot reach on its
        /// own: a list already on screen, and a refresh that failed over it.
        ///
        /// The clock is `RelayRobotRecord.previewNow`, so an offline row's "seen …" is
        /// the same words in every capture.
        static func preview(_ state: State = .signedOut, refreshFailure: String? = nil) -> YourReachiesModel {
            let model = YourReachiesModel(
                listing: PreviewListing(state: state, refreshFailure: refreshFailure),
                isSignedIn: { state != .signedOut },
                now: { RelayRobotRecord.previewNow }
            )
            model.state = state
            model.attemptedLoad = state != .loading && state != .signedOut
            return model
        }
    }

    private struct PreviewListing: CentralRobotListing {
        let state: YourReachiesModel.State
        let refreshFailure: String?

        func robots() async throws -> [CentralRobot] {
            if let refreshFailure {
                throw PreviewFailure(errorDescription: refreshFailure)
            }
            switch state {
            case let .listed(robots, _):
                return robots
            case .empty, .signedOut:
                return []
            case .needsSignIn:
                throw CentralRelayClient.Failure.unauthorized
            case let .failed(reason):
                throw PreviewFailure(errorDescription: reason)
            case .loading:
                // Kept complete for callers outside `YourReachiesScreen`; previews of
                // that screen suppress the request before it reaches this fixture.
                try await Task.sleep(for: .seconds(3600))
                return []
            }
        }
    }

    /// Carries a chosen message through `describe`, which falls back to
    /// `localizedDescription` for anything that is not a relay failure.
    private struct PreviewFailure: LocalizedError {
        let errorDescription: String?
    }
#endif
