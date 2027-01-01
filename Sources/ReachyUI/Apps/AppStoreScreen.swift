import HuggingFaceAuth
import ReachyDesign
import ReachyKit
import ReachyWidgetUI
import SwiftUI

/// The robot's app store: what is installed, what the Hub offers, and what is
/// running right now.
struct AppStoreScreen: View {
    let session: RobotSession
    /// The dock's model, adopted rather than owned: a row opens the same page the
    /// dock does, and that page carries Restart and Stop.
    let runningApp: RunningAppModel
    /// Threaded through to `AppDetailSheet`, which hosts the conversation link. Owned by
    /// `ReachyTabShell`; this screen only passes it on.
    let conversation: ConversationModel
    /// Opening the account sheet belongs to the root, which owns it. Discover needs
    /// it because a robot with no Hugging Face session has no catalogue to show.
    let signIn: () -> Void
    /// Whether the robot has a store to show. Web apps need none, so the tab stays.
    let isStoreAvailable: Bool
    let findRobot: () -> Void
    /// The robot's Wi-Fi is on Settings, which is where a robot that is offline on
    /// Hugging Face is brought back.
    let showSettings: () -> Void

    @State private var model: AppStoreModel
    @State private var install: AppInstallModel
    @State private var selected: RobotApp?
    @State private var showsHiddenAuthors = false
    @State private var webApps: JSAppsModel
    @State private var selectedWebApp: JSApp?
    @Environment(HFAccount.self) private var hfAccount: HFAccount?
    /// The root's. `nil` where a preview builds this screen on its own.
    @Environment(JSAppVisitHost.self) private var visit: JSAppVisitHost?
    @Environment(\.reachyPreviewMode) private var previewMode

    /// `model` is `nil` rather than a defaulted value: it now needs `session`, and a
    /// default argument cannot read another parameter.
    init(
        session: RobotSession,
        runningApp: RunningAppModel,
        model: AppStoreModel? = nil,
        install: AppInstallModel? = nil,
        conversation: ConversationModel? = nil,
        webApps: JSAppsModel? = nil,
        isStoreAvailable: Bool = true,
        signIn: @escaping () -> Void = {},
        findRobot: @escaping () -> Void = {},
        showSettings: @escaping () -> Void = {}
    ) {
        self.session = session
        self.runningApp = runningApp
        // Resolved here rather than in the argument's default, which would be a
        // `@MainActor` value in a position the `Apps/` targets refuse to compile.
        self.conversation = conversation ?? ConversationModel()
        self.signIn = signIn
        self.isStoreAvailable = isStoreAvailable
        self.findRobot = findRobot
        self.showSettings = showSettings
        let model = model ?? AppStoreModel(session: session)
        _model = State(initialValue: model)
        _webApps = State(initialValue: webApps ?? JSAppsModel(moderation: model.moderation))
        _install = State(initialValue: install ?? AppInstallModel(session: session))
    }

    var body: some View {
        @Bindable var model = model
        return List {
            Section {
                Picker(.reachy("Section"), selection: shownSection) {
                    ForEach(model.sections) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if showsWebApps {
                webAppsList
            } else if isStoreAvailable {
                storeContent
            }
        }
        .overlay {
            if showsWebApps {
                JSAppsOverlay(model: webApps, store: model, isEmpty: visibleWebApps.isEmpty)
            } else if !isStoreAvailable {
                AppsUnavailableView(isRemote: session.isRemote, findRobot: findRobot)
            } else if model.showsCommunityNotice {
                CommunityAppsNotice { model.moderation.acceptNotice() }
            } else if model.section == .discover, model.discoverNeedsHFSignIn {
                AppStoreSignInGate(signIn: signIn)
            } else if model.visibleApps.isEmpty, !model.isContentLoading {
                AppStoreEmptyState(model: model)
            }
        }
        .readablePage()
        .contentLoading(
            isPresented: isContentLoading,
            title: .reachy("Browsing the robot app aisle…")
        )
        .navigationTitle(.reachy("Apps"))
        .searchable(text: $model.searchText, prompt: String(localized: .reachy("Search apps")))
        .refreshable { await reload(refresh: true) }
        // An install is a minute of progress the reader may have put down; the end
        // of it is worth a tick either way.
        .sensoryFeedback(trigger: install.state) { _, state in
            switch state {
            case .succeeded, .daemonRestarted: .success
            case .failed: .error
            case .unconfirmed: .warning
            case .idle, .running: nil
            }
        }
        // No running-app inset here any more: the dock is mounted on the root
        // `TabView`, below the tab bar, and is on screen for every tab. A second
        // copy on this one would be the same control twice.
        .minimizedSearchToolbar()
        .toolbar { AppStoreFilterMenu(model: model, showsHiddenAuthors: $showsHiddenAuthors) }
        .reachyRefreshToolbar(isDisabled: model.loading || isContentLoading || webApps.isLoading) {
            await reload(refresh: true)
        }
        .sheet(item: $selected) { app in
            NavigationStack {
                AppDetailSheet(
                    app: app,
                    model: model,
                    session: session,
                    install: install,
                    runningApp: runningApp,
                    conversation: conversation
                ) { selected = nil }
            }
            .presentationDetents([.medium, .large])
            .reachySheet()
        }
        .sheet(isPresented: $showsHiddenAuthors) {
            NavigationStack {
                HiddenAuthorsScreen(moderation: model.moderation) { showsHiddenAuthors = false }
            }
            .reachySheet()
        }
        .modifier(JSAppsPresentation(
            session: session,
            model: webApps,
            isShown: showsWebApps,
            selected: $selectedWebApp
        ))
        // A page somebody asked for from outside this screen — `.system.open`, or a
        // tapped Spotlight row for an app entity. Keyed on the lists as well as on
        // the request, because the request routinely arrives before the catalogue
        // has loaded: `installed` is what a cold launch fills first, and a Discover
        // row needs the Hub round trip behind it.
        .onChange(of: openRequest, initial: true) { _, _ in openRequestedApp() }
        .task {
            guard !previewMode else { return }
            await reload()
        }
        // The account sheet links the robot over this screen, which stays mounted
        // under it, so `.task` does not run again. The account the link wrote is
        // the signal: Discover asks again the moment the robot is signed in.
        .onChange(of: session.knownRobotHFAccount?.isLoggedIn) { _, isLoggedIn in
            guard !previewMode, isLoggedIn == true, model.discoverNeedsHFSignIn else { return }
            Task { await reload() }
        }
    }

    @ViewBuilder
    private var storeContent: some View {
        // A 1.13 relay lists, updates and removes like the LAN, and the app's
        // page says the one thing it still cannot do.
        if model.isOverRelay, !model.listsInstalled {
            Section {
                AppStoreRelayNotice()
            }
        }

        if model.isHeldRemotely {
            Section {
                AppStoreRemoteSessionNotice(holder: model.lockHolder)
            }
        }

        if let lastError = model.lastError, !model.isContentLoading {
            Section {
                Text(lastError)
                    .font(Typography.status)
                    .foregroundStyle(Tone.danger.style)
            }
        }

        Section {
            // Nothing under the notice: a row behind an overlay is a stranger's
            // app shown before the agreement the overlay asks for.
            ForEach(model.showsCommunityNotice ? [] : model.visibleApps) { app in
                Button {
                    selected = app
                } label: {
                    AppStoreRow(
                        app: app,
                        isInstalled: model.isInstalled(app),
                        isRunning: model.isRunning(app),
                        hasUpdate: model.hasUpdate(app),
                        isStartupApp: model.isStartupApp(app),
                        isPinned: model.isPinned(app)
                    )
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .leading) {
                    pinButton(for: app)
                }
                // Both gestures, on purpose: the swipe is the fast path for a
                // reader who knows it is there, the menu is the discoverable one
                // and the only one with room for a second action.
                .contextMenu {
                    if model.canStart(app) {
                        Button {
                            Task { await model.start(app, session: session) }
                        } label: {
                            Label(.reachy("Start"), systemImage: "play.fill")
                        }
                    }
                    pinButton(for: app)
                    AppModerationActions(app: app, store: model)
                }
            }
        }

        if model.hidesSomeOfDiscover {
            Section {
                HiddenAuthorsButton(isPresented: $showsHiddenAuthors)
            } footer: {
                Text(.reachy("Apps by authors you hid are left out of Discover."))
            }
        }
    }

    /// Everything resolving a requested page waits on, in one `Equatable` value —
    /// the `RoutingTrigger` shape `RootCallLifecycle` uses. The counts rather than
    /// the arrays: what matters is that a list *changed*, and comparing two
    /// catalogues of four hundred apps on every redraw is not free.
    private struct OpenRequest: Equatable {
        let appID: String?
        let installedCount: Int
        let catalogueCount: Int
    }

    private var openRequest: OpenRequest {
        OpenRequest(
            appID: model.requestedAppID,
            installedCount: model.installed.count,
            catalogueCount: model.catalogue.count
        )
    }

    /// Opens the page for an app named from outside this screen.
    ///
    /// **Installed first, deliberately.** The two lists key on the same `RobotApp.id`
    /// but only the installed one is filled without a Hub round trip, and an app
    /// somebody asks to open by name is overwhelmingly one they have.
    ///
    /// An id that matches nothing is *kept* while the screen is still loading and
    /// dropped once it is not: a request cleared mid-load would be a page that never
    /// opens for a reader whose catalogue was a second behind, and a request kept
    /// for ever would open a page the moment an unrelated app was installed.
    private func openRequestedApp() {
        guard let id = model.requestedAppID else { return }
        if let app = model.installed.first(where: { $0.id == id })
            ?? model.catalogue.first(where: { $0.id == id })
        {
            model.requestedAppID = nil
            selected = app
        } else if !model.isContentLoading, !model.loading {
            model.requestedAppID = nil
        }
    }

    private func reload(refresh: Bool = false) async {
        if showsWebApps, refresh {
            await webApps.loadCatalogue(refresh: true)
            await webApps.refreshAccess(session: session, username: hfAccount?.signedInUsername, refresh: true)
        } else if isStoreAvailable {
            await model.load(session: session, refresh: refresh)
        }
    }

    private var showsWebApps: Bool {
        model.shownSection == .webApps
    }

    /// The choice as far as the transport allows it, so that the control always has a
    /// selected segment.
    private var shownSection: Binding<AppStoreModel.Section> {
        Binding { model.shownSection } set: { model.section = $0 }
    }

    private var isContentLoading: Bool {
        guard !showsWebApps else {
            return webApps.isLoading && webApps.apps.isEmpty && !webApps.showsNotice
        }
        return isStoreAvailable && model.isContentLoading && !model.showsCommunityNotice
    }

    private var visibleWebApps: [JSApp] {
        webApps.visibleApps(scope: model.scope, sort: model.sort, search: model.searchText)
    }

    private var webAppsList: some View {
        JSAppsList(
            model: webApps,
            apps: visibleWebApps,
            opening: visit.flatMap { $0.isOpening ? $0.state.app : nil },
            fix: fix,
            select: { selectedWebApp = $0 },
            open: openWebApp,
            showHiddenAuthors: { showsHiddenAuthors = true }
        )
    }

    /// An app's first open goes through its page, whose Open is the consent for that
    /// app (`JSAppDetailSheet`).
    private func openWebApp(_ app: JSApp) {
        if let username = hfAccount?.signedInUsername, webApps.moderation.hasGrantedSignIn(to: app, of: username) {
            visit?.send(.open(app))
        } else {
            selectedWebApp = app
        }
    }

    private func fix(_ missing: JSAppsAccess.Missing) {
        switch missing {
        case .account, .robotLink: signIn()
        case .remoteAccess: showSettings()
        case .nothingToDo: break
        }
    }

    /// One button, two hosts — the swipe and the menu must not drift into saying
    /// different things about the same app.
    private func pinButton(for app: RobotApp) -> some View {
        Button {
            model.togglePin(app)
        } label: {
            Label(
                model.isPinned(app) ? .reachy("Unpin") : .reachy("Pin"),
                systemImage: model.isPinned(app) ? "pin.slash" : "pin"
            )
        }
    }
}

private extension View {
    @ViewBuilder
    func minimizedSearchToolbar() -> some View {
        #if os(iOS)
            if #available(iOS 26.0, *) {
                searchToolbarBehavior(.minimize)
            } else {
                self
            }
        #else
            self
        #endif
    }
}
