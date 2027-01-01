import Foundation
import Observation
import ReachyDesign
import ReachyKit

/// Drives the robot's app store: what is installed, what could be, and what is
/// running right now.
@MainActor
@Observable
final class AppStoreModel {
    var section: Section = .installed
    var searchText = ""
    /// An app somebody asked to see the page of, from outside the screen — a
    /// `.system.open` intent or a tapped Spotlight row. Held here rather than in
    /// `AppStoreScreen` because the request can arrive before that screen exists,
    /// and because resolving it may take a catalogue load; the screen clears it once
    /// it has a row to open. An id this robot has never heard of stays until the
    /// lists settle and is then dropped rather than guessed at.
    var requestedAppID: String?
    var scope: Scope = .all
    var sort: Sort = .recommended

    /// Held so `runningApp` can read through to it. The mutating calls still take a
    /// session of their own — collapsing them is a separate change.
    let session: RobotSession

    private(set) var installed: [RobotApp] = []
    private(set) var catalogue: [RobotApp] = []
    private(set) var startupApp: String?
    private(set) var updates: AppUpdatesSummary?
    private(set) var lock: RobotAppLockStatus?
    private(set) var loading = false
    private(set) var busy = false
    private(set) var lastError: String?
    /// The robot searches the Hub with the token it stores, and an expired one
    /// collapses that search to `[]` rather than to an error — the daemon catches
    /// the 401. A catalogue missing four hundred entries then looks exactly like a
    /// complete one, which is why Discover has to say so itself.
    /// Written by `readRobotHFLink` alone, which lives in a file of its own.
    var discoverNeedsHFSignIn = false
    /// A successful answer, including `[]`, is different from never having received
    /// the catalogue. That distinction keeps empty and loading states honest.
    private var hasCatalogueResult = false
    private var attemptedCatalogueLoad = false
    /// These rows came off disk and the robot has not been asked yet. Two things
    /// follow: the next `load` must go to the network even though the session
    /// already holds the list, and it must do so without saying anything.
    private var catalogueIsWarmed = false

    /// Coalesces overlapping loads: a slow catalogue must not overwrite the result
    /// of a refresh the user asked for afterwards (`MovesModel`'s pattern).
    private var loadID: UUID?

    /// Ids this visit installed over the relay, which keeps no list to read back.
    /// See `relayTwin(of:)`.
    private(set) var installedOverRelay: Set<String> = []
    /// `apps.check_update` answers by installed name, from daemon 1.13.0's relay,
    /// which has no summary to fill `updates` from. See `checkUpdateOverRelay`.
    var relayUpdates: [String: Bool] = [:]

    private let pins: PinnedAppStore
    /// Mirrors the store so `@Observable` sees a pin land. Reading the store in
    /// `visibleApps` would leave the list stale until something else redrew it.
    private var pinnedIDs: [String] = []

    /// Report, hide and the notice — see `AppModeration` and `AppStoreModel+Moderation.swift`.
    let moderation: AppModeration

    /// `moderation` is `nil` rather than a defaulted value, for `AppStoreScreen`'s reason.
    init(session: RobotSession, pins: PinnedAppStore = PinnedAppStore(), moderation: AppModeration? = nil) {
        self.session = session
        self.pins = pins
        self.moderation = moderation ?? AppModeration()
        if let robotID = session.connectedRobotID {
            pinnedIDs = pins.pinned(for: robotID)
        }
        // Seeded here rather than in `.task`, which runs after the first frame:
        // the whole point of the disk cache is that the frame is not a spinner.
        // `RobotSession.warmCatalogues` has already put this in memory, before the
        // connect gate came down and before this model existed.
        guard let cached = session.cachedAppCatalogue else { return }
        catalogue = cached.filter { !$0.isInstalled }
        installed = cached.filter(\.isInstalled)
        // Not a lie about either flag: a warmed record *is* a successful answer —
        // from this robot, checked against its identity, inside its freshness
        // window. What it is not is a *current* one, which `catalogueIsWarmed` says.
        hasCatalogueResult = true
        attemptedCatalogueLoad = true
        catalogueIsWarmed = true
    }

    /// Read through rather than stored: the session is the single writer, and the
    /// global dock renders the same value. Two copies would drift the moment one
    /// screen acted and the other did not hear about it.
    var runningApp: RobotAppStatus? {
        session.runningApp
    }

    /// Initial load and a retry without data replace the empty content area. Refreshing
    /// a catalogue already on screen does not.
    var isContentLoading: Bool {
        !hasCatalogueResult && (loading || !attemptedCatalogueLoad)
    }

    /// Section, then scope, then the search field, then the order. The scope runs
    /// over both sections rather than only over Discover: an installed app carries
    /// the card the daemon saved for it, so "official" and "private" mean the same
    /// thing on either side — and an installed app whose metadata the daemon lost
    /// answers `.community`, which is the honest reading of an unattributed app.
    /// A hidden author leaves Discover alone (`AppModeration`).
    var visibleApps: [RobotApp] {
        let apps: [RobotApp] = switch shownSection {
        case .installed: installed
        case .discover: discoverNeedsHFSignIn ? [] : catalogue.filter { !moderation.isHidden($0) }
        case .webApps: []
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = apps.filter { scope.admits($0) && (query.isEmpty || $0.matchesSearch(query)) }
        // A pin lifts, it never filters — a scope or a search that excludes a pinned
        // app still excludes it — and it lifts above whatever order is in force,
        // because it is a shortcut rather than an opinion about ranking.
        //
        // Stable by way of the index: `Array.sorted` is not, and the order underneath
        // is either the daemon's curated one or the reader's own choice. Neither may
        // be shuffled by the lift.
        return sort.applied(to: matched)
            .enumerated()
            .sorted { left, right in
                let ranks = (rank(of: left.element), rank(of: right.element))
                return ranks.0 == ranks.1 ? left.offset < right.offset : ranks.0 < ranks.1
            }
            .map(\.element)
    }

    /// Pinned apps in the order they were pinned, everything else after them.
    private func rank(of app: RobotApp) -> Int {
        pinnedIDs.firstIndex(of: app.id) ?? pinnedIDs.count
    }

    func isPinned(_ app: RobotApp) -> Bool {
        pinnedIDs.contains(app.id)
    }

    /// Keyed by `RobotApp.id` — `spaceID ?? name` — so a card pinned in Discover and
    /// its installed row are two keys when the Space slug differs from the Python
    /// entry point. The pin then reads as lost on install; re-pinning is one tap.
    /// `installedTwin(of:)` could join them, at the cost of a store that has to be
    /// rewritten whenever the daemon renames a thing.
    func togglePin(_ app: RobotApp) {
        guard let robotID = session.connectedRobotID else { return }
        pins.toggle(app.id, for: robotID)
        pinnedIDs = pins.pinned(for: robotID)
    }

    /// Whether anything but the defaults is in force — the toolbar's glyph fills in
    /// to say so, because a menu that hides its own state is a list a reader cannot
    /// explain.
    ///
    /// A pin is not in it: it reorders, it does not narrow, so a reader who sees
    /// fewer rows than they expect is never looking at a pin.
    var isFiltering: Bool {
        scope != .all || sort != .recommended
    }

    /// Fetches the catalogue, and over warmed rows does it silently.
    ///
    /// A revalidation nobody asked for reports nothing either way. It may not
    /// write into `lastError` — a red line under a perfectly usable menu is noise
    /// with nothing to act on — and it may not clear it either, or a background
    /// read would wipe the refusal from a Start or a Stop somebody is still
    /// reading. The user's own Refresh is the opposite: they asked, so the answer
    /// is theirs.
    func load(session: RobotSession, refresh: Bool = false) async {
        let silent = catalogueIsWarmed && !refresh
        let requestID = UUID()
        loadID = requestID
        loading = true
        defer {
            if loadID == requestID {
                loading = false
            }
        }

        // Ahead of the catalogue, so a robot linked since the gate went up is
        // asked for a fresh list rather than answered out of the stale one.
        let linkedSinceGate = await readRobotHFLink(session: session)

        do {
            // One `list-available` carries the catalogue and the installed list
            // together (`list_all_available_apps`), so the two sections cost one
            // round trip rather than two.
            //
            // `refresh` is forced over warmed rows: the session holds the same list
            // in memory, so without it this call answers from the cache it was
            // warmed from and the robot is never asked at all.
            let apps = try await session.appCatalogue(refresh: refresh || catalogueIsWarmed || linkedSinceGate)
            guard loadID == requestID, !Task.isCancelled else { return }
            catalogue = apps.filter { !$0.isInstalled }
            takeInstalled(from: apps)
            hasCatalogueResult = true
            attemptedCatalogueLoad = true
            catalogueIsWarmed = false
            if !silent {
                lastError = nil
            }
        } catch {
            guard loadID == requestID, !Task.isCancelled else { return }
            attemptedCatalogueLoad = true
            // The warmed rows stay on screen and `catalogueIsWarmed` stays true —
            // the debt to the robot is not paid, so the next visit tries again.
            if !silent {
                lastError.recordDaemonFailure(error)
            }
            return
        }

        // Everything below is decoration: a robot whose store loaded is usable
        // even if its update check timed out.
        //
        // The running app is not assigned here — `currentApp()` writes it into the
        // session. A failed call therefore leaves the last known app standing
        // rather than blanking the dock, which is what a mid-restart daemon
        // deserves. A 1.13 relay's installed list goes first, so the running app
        // is described from it.
        guard await readInstalledOverRelay(requestID) else { return }
        _ = try? await session.currentApp()
        // The relay carries the startup app from daemon 1.14.0, and neither of the
        // other two below — the lock and the update check are HTTP — so asking for
        // those would collect two refusals.
        guard !isOverRelay else {
            let startupApp = await startupAppOverRelay()
            if loadID == requestID, !Task.isCancelled {
                self.startupApp = startupApp
            }
            return
        }
        // Read first, assign behind the same guard as the catalogue: a refresh
        // started meanwhile must not have its decoration overwritten by this
        // older load finishing last.
        let lock = try? await session.appLockStatus()
        let startupApp = try? await session.startupApp()
        // `force` goes past the cache the daemon keeps: only a Refresh the user asked for.
        let updates = try? await session.appUpdates(force: refresh)
        guard loadID == requestID, !Task.isCancelled else { return }
        self.lock = lock
        self.startupApp = startupApp
        // Kept on failure: cleared badges would assert that everything is up to date.
        self.updates = updates ?? self.updates
    }

    /// The installed half of `list-available`. A 1.13 relay's catalogue is the Hub's
    /// and holds nothing installed, so the robot's own list is read instead of the
    /// section being blanked here (`readInstalledOverRelay`).
    private func takeInstalled(from apps: [RobotApp]) {
        guard !session.hasRelayAppStore else { return }
        installed = apps.filter(\.isInstalled)
    }

    /// False when a later load took over while this one waited.
    private func readInstalledOverRelay(_ requestID: UUID) async -> Bool {
        guard session.hasRelayAppStore, let listed = try? await session.installedApps(refresh: true) else {
            return true
        }
        guard loadID == requestID, !Task.isCancelled else { return false }
        installed = listed
        return true
    }

    /// Whether the context menu may offer Start.
    ///
    /// Every condition `AppDetailSheet` renders as a banner or a disabled button has
    /// to be a condition here instead: a menu has nowhere to put the sentence that
    /// would explain the refusal. A sleeping robot is not among them — `startApp`
    /// wakes it — while a stopped backend is, being a 90 s job of its own.
    func canStart(_ app: RobotApp) -> Bool {
        isInstalled(app)
            && runningApp?.isBusy != true
            && !busy
            && !isHeldRemotely
            && session.isBackendRunning
    }

    func start(_ app: RobotApp, session: RobotSession) async {
        guard let twin = installedTwin(of: app) else { return }
        await run { _ = try await session.startApp(named: twin.name) }
    }

    /// `nil` clears it. Sent under the installed name, which is the only one the
    /// daemon will accept.
    func setStartupApp(_ app: RobotApp?, session: RobotSession) async {
        let name = app.flatMap { installedTwin(of: $0)?.name }
        await run { startupApp = try await session.setStartupApp(name) }
    }

    /// Re-reads what an install or removal changed, without re-fetching the
    /// catalogue from Hugging Face.
    /// Enough to say whether this app is installed, whether it auto-starts, and
    /// which installed row its commands are keyed by — without the Hugging Face
    /// round trip the catalogue costs.
    ///
    /// The detail sheet opens from two places now, and only one of them has been
    /// through the store: reached from the dock it would otherwise offer "Install"
    /// for the app currently running.
    func loadInstalledIfNeeded(session: RobotSession) async {
        guard installed.isEmpty else { return }
        installed = await (try? session.installedApps()) ?? installed
        startupApp = try? await session.startupApp()
    }

    /// Over the relay nothing can be re-read, so the job's own outcome is the
    /// record: an install the robot confirmed is an installed app for the rest of
    /// this visit.
    func reloadInstalled(session: RobotSession, after job: AppInstallModel.State) async {
        guard listsInstalled else {
            if case let .succeeded(.install(app)) = job {
                installedOverRelay.insert(app.id)
            }
            return
        }
        installed = await (try? session.installedApps(refresh: true)) ?? installed
        _ = try? await session.currentApp()
        // An update just ran, or an app came or went: an earlier check is stale.
        relayUpdates = [:]
        // Removing the startup app clears it on the robot, so the old reading is stale.
        if offersStartupApp {
            startupApp = try? await session.startupApp()
        }
    }

    private func run(_ work: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await work()
            lastError = nil
        } catch {
            lastError.recordAppStoreFailure(error)
        }
    }
}

#if DEBUG
    extension AppStoreModel {
        /// A store parked in one state. Lives here rather than in `Previews/`:
        /// everything it writes is `private(set)`, which `@testable` does not reach
        /// from another module.
        ///
        /// The running app is **not** a parameter here any more — it lives on the
        /// session, which the dock reads too. Park it with
        /// `RobotSession.preview(runningApp:)` and hand that same session in, or the
        /// screen and the dock will be looking at two different robots.
        ///
        /// `session` defaults to `nil` rather than to a value: a default argument is
        /// evaluated nonisolated, and `RobotSession` is main-actor isolated.
        static func preview(
            session: RobotSession? = nil,
            section: Section = .discover,
            scope: Scope = .all,
            sort: Sort = .recommended,
            catalogue: [RobotApp] = RobotApp.previewCatalogue,
            installed: [RobotApp] = RobotApp.previewInstalled,
            startupApp: String? = nil,
            hasUpdate: Bool = false,
            lock: RobotAppLockStatus? = nil,
            loading: Bool = false,
            error: String? = nil,
            pinned: [String] = [],
            needsHFSignIn: Bool = false,
            installedOverRelay: [String] = [],
            moderation: AppModeration? = nil
        ) -> AppStoreModel {
            // The notice is accepted unless asked otherwise, so that no reference of
            // Discover taken before it existed comes out as the notice instead.
            let model = AppStoreModel(session: session ?? .preview(), moderation: moderation ?? .preview())
            model.installedOverRelay = Set(installedOverRelay)
            model.section = section
            // Assigned, not toggled through the store: a preview renders the state it
            // was handed and must not write to the reader's own `UserDefaults`.
            model.pinnedIDs = pinned
            model.scope = scope
            model.sort = sort
            model.catalogue = catalogue
            model.installed = installed
            // A preview is the state it was handed, never a debt to a robot.
            model.catalogueIsWarmed = false
            model.startupApp = startupApp
            model.lock = lock
            model.loading = loading
            model.lastError = error
            model.discoverNeedsHFSignIn = needsHFSignIn
            model.hasCatalogueResult = !catalogue.isEmpty || !installed.isEmpty || (!loading && error == nil)
            model.attemptedCatalogueLoad = !loading || model.hasCatalogueResult
            if hasUpdate, let first = installed.first {
                model.updates = .preview(appName: first.name)
            }
            return model
        }
    }

#endif
