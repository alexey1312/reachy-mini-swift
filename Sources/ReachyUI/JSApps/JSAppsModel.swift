import Foundation
import Observation
import ReachyKit

/// The Web apps section's lists: Pollen's catalogue, and what this account and this
/// robot still need before an app can open.
///
/// It opens nothing. The visit belongs to the root (`JSAppVisitHost`), because it
/// outlives the connection that this list belongs to.
@MainActor
@Observable
final class JSAppsModel {
    /// The store's own, so that an author hidden in Discover is hidden here at once.
    let moderation: AppModeration
    /// The whole catalogue, as Pollen's server sends it. A screen draws `visibleApps`.
    private(set) var apps: [JSApp] = []
    private(set) var lastError: String?
    private(set) var hasCatalogue = false
    private(set) var isLoading = false
    /// `nil` until the first reading. Nothing is called missing before that.
    private(set) var access: JSAppsAccess?

    private let catalogue: JSAppCatalogue

    /// `moderation` is `nil` rather than a defaulted value, for `AppStoreModel`'s
    /// reason: a main-actor default fails the `Apps/` build.
    init(catalogue: JSAppCatalogue = JSAppCatalogue(), moderation: AppModeration? = nil) {
        self.catalogue = catalogue
        self.moderation = moderation ?? AppModeration()
    }

    var showsNotice: Bool {
        !moderation.hasAccepted(.webApps)
    }

    /// The apps the list draws: none before the agreement, and none by an author the
    /// reader hid.
    ///
    /// **The notice is part of this list, unlike in the Python store.** A screen can
    /// draw a row only through this property, so no stranger's app reaches the screen
    /// before the agreement, whatever the screen forgets.
    func visibleApps(
        scope: AppStoreModel.Scope = .all,
        sort: AppStoreModel.Sort = .recommended,
        search: String = ""
    ) -> [JSApp] {
        guard !showsNotice else { return [] }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = apps.filter {
            !moderation.isHidden($0) && scope.admits($0) && (query.isEmpty || $0.matchesSearch(query))
        }
        return sort.applied(to: matched)
    }

    /// Whether hiding is what took apps out of the list.
    var hidesSomeApps: Bool {
        !showsNotice && apps.contains { moderation.isHidden($0) }
    }

    /// Whether an app may be opened as far as anybody knows. A reading that is not
    /// there yet stops nothing: the open says what went wrong.
    var canOpen: Bool {
        access?.missing == nil
    }

    func loadCatalogue(refresh: Bool = false) async {
        guard refresh || !hasCatalogue, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            apps = try await catalogue.apps()
            hasCatalogue = true
            lastError = nil
        } catch {
            guard let message = RobotSession.message(for: error) else { return }
            lastError = message
        }
    }

    /// Reads the three conditions. A session over the relay is itself the proof of the
    /// last two, and its robot cannot be asked about them over the data channel.
    func refreshAccess(session: RobotSession, username: String?, refresh: Bool = false) async {
        guard let identity = session.connectedIdentity, !session.isLent else { return }
        guard !session.isRemote else {
            access = JSAppsAccess(account: username == nil ? .signedOut : .signedIn)
            return
        }
        let robotAccount = try? await session.robotHFAccount(refresh: refresh)
        let relay = try? await session.relayStatus()
        guard !Task.isCancelled else { return }
        access = JSAppsAccess(
            username: username,
            hasHardwareID: identity.hardwareID != nil,
            robotAccount: robotAccount,
            relay: relay
        )
    }
}

extension AppStoreModel.Scope {
    /// Every web app in the catalogue is a public Space, so the private scope is not
    /// offered for them.
    static let webApps: [Self] = [.all, .official, .community]

    func admits(_ app: JSApp) -> Bool {
        switch self {
        case .all, .privateSpaces: true
        case .official: app.isOfficial
        case .community: !app.isOfficial
        }
    }
}

extension AppStoreModel.Sort {
    /// The catalogue gives no dates.
    static let webApps: [Self] = [.recommended, .name, .author, .likes]

    func applied(to apps: [JSApp]) -> [JSApp] {
        func byTitle(_ lhs: JSApp, _ rhs: JSApp) -> Bool {
            switch lhs.title.localizedStandardCompare(rhs.title) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: lhs.id < rhs.id
            }
        }
        switch self {
        case .recommended, .published, .updated:
            return apps
        case .name:
            return apps.sorted(by: byTitle)
        case .author:
            return apps.sorted { lhs, rhs in
                let order = (lhs.author ?? "").localizedStandardCompare(rhs.author ?? "")
                return order == .orderedSame ? byTitle(lhs, rhs) : order == .orderedAscending
            }
        case .likes:
            return apps.sorted { lhs, rhs in
                let likes = (lhs.likes ?? 0, rhs.likes ?? 0)
                return likes.0 == likes.1 ? byTitle(lhs, rhs) : likes.0 > likes.1
            }
        }
    }
}

extension JSApp {
    func matchesSearch(_ query: String) -> Bool {
        [title, author, id, summary]
            .compactMap(\.self)
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

#if DEBUG
    extension JSAppsModel {
        /// Parked in one state, for a preview. Nothing is fetched, and the reader's own
        /// choices are not read (`AppModeration.preview`).
        static func preview(
            apps: [JSApp] = JSApp.previewCatalogue,
            isLoading: Bool = false,
            lastError: String? = nil,
            access: JSAppsAccess? = JSAppsAccess(),
            moderation: AppModeration? = nil
        ) -> JSAppsModel {
            let model = JSAppsModel(moderation: moderation ?? .preview())
            model.apps = apps
            model.hasCatalogue = !isLoading && lastError == nil
            model.isLoading = isLoading
            model.lastError = lastError
            model.access = access
            return model
        }
    }
#endif
