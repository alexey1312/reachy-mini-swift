import HuggingFaceAuth
import ReachyDesign
import ReachyKit
import SwiftUI

/// What stands over the web apps' list: the notice, a catalogue that did not load, and
/// a search that found nothing.
struct JSAppsOverlay: View {
    let model: JSAppsModel
    /// Holds the search and the filter, which the two catalogues share.
    let store: AppStoreModel
    let isEmpty: Bool

    var body: some View {
        if model.showsNotice {
            CommunityAppsNotice(notice: .webApps) { model.moderation.accept(.webApps) }
        } else if model.apps.isEmpty, let error = model.lastError {
            ContentUnavailableView {
                Label(.reachy("Web apps unavailable"), systemImage: "wifi.exclamationmark")
            } description: {
                Text(verbatim: error)
            } actions: {
                Button(.reachy("Refresh")) { Task { await model.loadCatalogue(refresh: true) } }
            }
        } else if isEmpty, model.hasCatalogue, model.canOpen {
            nothingFound
        }
    }
}

private extension JSAppsOverlay {
    @ViewBuilder
    var nothingFound: some View {
        if !store.searchText.isEmpty {
            ContentUnavailableView.search(text: store.searchText)
        } else if store.scope != .all {
            ContentUnavailableView {
                Label(.reachy("Nothing matches this filter"), systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(.reachy("No app in this section is filed under that heading."))
            } actions: {
                Button(.reachy("Show all apps")) { store.scope = .all }
            }
        } else {
            EmptyListView(
                .reachy("Nothing to show"),
                description: model.hidesSomeApps
                    ? .reachy("Every app here is by an author you hid.")
                    : .reachy("The catalogue of web apps is empty.")
            )
        }
    }
}

/// The web apps' share of the Apps tab: when their lists are read, and an app's page.
struct JSAppsPresentation: ViewModifier {
    let session: RobotSession
    let model: JSAppsModel
    let isShown: Bool
    @Binding var selected: JSApp?

    /// The app to open once its page is gone. The question and the cover belong to the
    /// root, and neither comes up over a sheet that is still leaving.
    @State private var opening: JSApp?
    @Environment(HFAccount.self) private var hfAccount: HFAccount?
    @Environment(JSAppVisitHost.self) private var visit: JSAppVisitHost?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.reachyPreviewMode) private var previewMode

    func body(content: Content) -> some View {
        content
            .sheet(item: $selected, onDismiss: pageLeft) { app in
                NavigationStack {
                    JSAppDetailSheet(app: app, model: model, open: { open(app) }, dismiss: { selected = nil })
                }
                .reachySheet()
            }
            .task(id: isShown) {
                guard isShown, !previewMode else { return }
                await model.loadCatalogue()
            }
            .task(id: reading) {
                guard isShown, !previewMode, scenePhase == .active else { return }
                await model.refreshAccess(session: session, username: hfAccount?.signedInUsername)
            }
    }

    /// Everything the three conditions turn on that this app can see change.
    private struct Reading: Equatable {
        let isShown: Bool
        let isActive: Bool
        let username: String?
        let robotAccount: HFAuthStatus?
        let phase: RobotSession.ConnectionPhase
    }

    private var reading: Reading {
        Reading(
            isShown: isShown,
            isActive: scenePhase == .active,
            username: hfAccount?.signedInUsername,
            robotAccount: session.knownRobotHFAccount,
            phase: session.phase
        )
    }

    private func open(_ app: JSApp) {
        guard let username = hfAccount?.signedInUsername else { return }
        model.moderation.grantSignIn(to: app, of: username)
        opening = app
        selected = nil
    }

    private func pageLeft() {
        guard let app = opening else { return }
        opening = nil
        visit?.send(.open(app))
    }
}

extension HFAccount {
    /// The name of a session that can be used now. `username` also names one that
    /// lapsed.
    var signedInUsername: String? {
        if case let .signedIn(username) = state {
            username
        } else {
            nil
        }
    }
}
