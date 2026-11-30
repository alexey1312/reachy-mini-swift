import AuthenticationServices
import ReachyDesign
import ReachyKit
import SwiftUI

// The #159 prototype, which ships to nobody (ADR 0006).
#if DEBUG
    /// The #159 prototype's way in: Settings → Advanced → Web apps, `DEBUG` only.
    ///
    /// It is a measuring instrument rather than a store, and it is laid out as one.
    /// Each section answers one of ADR 0006's open questions on a real robot — whether
    /// a narrow token is enough for central, whether this robot is reachable that way,
    /// and what each app asks for — before an app is opened at all. The store a user
    /// would see is designed after those answers, not before.
    ///
    /// **It lists strangers' apps, so it carries guideline 1.2's three things**: the
    /// web apps' notice stands in front of everything until it is agreed to, each
    /// row's menu offers Report and Hide, and the hidden authors are one tap away
    /// whenever anybody is hidden. All three are the Python store's own pieces.
    ///
    /// Every state but the sign-in sheet has a preview (`JSAppsPrototypePreviews`),
    /// handed a parked `JSAppsPrototypeModel.preview(…)`. The sheet is
    /// `ASWebAuthenticationSession`'s, and the row's menu is a context menu: neither
    /// captures.
    struct JSAppsPrototypeScreen: View {
        let session: RobotSession
        @State private var model: JSAppsPrototypeModel
        @State private var showsHiddenAuthors = false
        @Environment(\.reachyOpenJSApp) private var openJSApp
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.reachyPreviewMode) private var previewMode
        #if os(iOS) || os(visionOS)
            @Environment(\.windowScene) private var windowScene
        #endif

        /// What hiding does, as the hidden authors' list says it when this screen
        /// opens it: the list is shared with Discover, so it names both.
        static let hiddenAuthorsFooter: LocalizedStringResource = .reachy(
            // swiftlint:disable:next line_length
            "Their apps are left out of Discover and of the web apps on this device. Apps already on the robot stay installed."
        )

        /// `model` is `nil` rather than a defaulted value: a main-actor default
        /// compiles in the SwiftPM targets and fails in the `Apps/` ones.
        init(session: RobotSession, model: JSAppsPrototypeModel? = nil) {
            self.session = session
            _model = State(initialValue: model ?? JSAppsPrototypeModel())
        }

        var body: some View {
            Form {
                // Nothing at all until the agreement. The rows are strangers' apps,
                // and the sign-in above them is the one the notice describes.
                if !model.showsCommunityNotice {
                    accessSection
                    robotSection
                    appsSection
                    if !model.moderation.hiddenAuthors.isEmpty {
                        hiddenAuthorsSection
                    }
                }
            }
            .formStyle(.grouped)
            .overlay {
                if model.showsCommunityNotice {
                    CommunityAppsNotice(notice: .webApps) { model.moderation.accept(.webApps) }
                }
            }
            .navigationTitle(.reachy("Web apps"))
            .sheet(isPresented: $showsHiddenAuthors) {
                NavigationStack {
                    HiddenAuthorsScreen(
                        moderation: model.moderation,
                        footer: Self.hiddenAuthorsFooter
                    ) { showsHiddenAuthors = false }
                }
                .reachySheet()
            }
            .task {
                guard !previewMode else { return }
                await model.loadCatalogue()
            }
        }

        private var hardwareID: String? {
            session.connectedIdentity?.hardwareID
        }

        /// The window this screen is drawn in, so that the sign-in sheet opens in it
        /// and not in whichever window is in front (`WindowSceneHandle`). `nil` on a
        /// Mac, where the key window is the one the click came from.
        private var presentingWindow: ASPresentationAnchor? {
            #if os(iOS) || os(visionOS)
                windowScene?.current?.keyWindow
            #else
                nil
            #endif
        }

        private var accessSection: some View {
            Section {
                if model.isAuthorized {
                    LabeledContent(.reachy("Signed in as"), value: model.webAccount.username ?? "")
                } else {
                    Button(.reachy("Authorize web apps")) {
                        Task { await model.authorize(hardwareID: hardwareID, presentingWindow: presentingWindow) }
                    }
                    .disabled(model.isAuthorizing)
                }
                if let error = model.authorizationError {
                    Text(verbatim: error)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(.reachy("Access"))
            } footer: {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "A second Hugging Face sign-in for openid and profile only, held in memory. Web apps get this token, never the account's own."
                    )
                )
            }
        }

        private var robotSection: some View {
            Section {
                switch model.robot {
                case .unknown:
                    Text(.reachy("Authorize first."))
                        .foregroundStyle(.secondary)
                case .resolving:
                    ProgressView()
                case let .found(robot):
                    LabeledContent(.reachy("Robot"), value: robot.displayName)
                    LabeledContent(.reachy("Peer"), value: robot.peerID)
                    if robot.isBusy {
                        LabeledContent(.reachy("Held by"), value: robot.activeApp ?? "")
                    }
                case let .notListed(count):
                    Text(.reachy("Central listed \(count) robots for this account, and not this one."))
                case let .failed(reason):
                    Text(verbatim: reason)
                        .foregroundStyle(.secondary)
                }
                if model.isAuthorized {
                    Button(.reachy("Ask central again")) {
                        Task { await model.resolveRobot(hardwareID: hardwareID) }
                    }
                }
            } header: {
                Text(.reachy("Through central"))
            } footer: {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "Over the relay this app's own session is ended while a web app runs, and dialled again afterwards."
                    )
                )
            }
        }

        private var appsSection: some View {
            Section {
                if model.isLoadingCatalogue, model.apps.isEmpty {
                    ProgressView()
                }
                if let error = model.catalogueError {
                    Text(verbatim: error)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.visibleApps) { app in
                    Button {
                        open(app)
                    } label: {
                        row(for: app)
                    }
                    .disabled(openJSApp == nil)
                    // Outside `disabled`, so that a row which cannot open can still
                    // be reported and its author hidden.
                    .contextMenu {
                        AppModerationActions(app: app, moderation: model.moderation)
                    }
                }
            } header: {
                Text(.reachy("Catalogue"))
            } footer: {
                Text(catalogueFooter)
            }
        }

        /// The row's menu is the only place Report and Hide are offered, because a
        /// web app has no page of its own before it opens. So the footer names the
        /// gesture that opens the menu, which is a different one on a Mac.
        private var catalogueFooter: LocalizedStringResource {
            #if os(macOS)
                .reachy("Control-click an app to report it or to hide its author's apps.")
            #else
                .reachy("Touch and hold an app to report it or to hide its author's apps.")
            #endif
        }

        /// The way back from Hide, shown whenever anybody is hidden: the list of
        /// hidden authors is shared with Discover, and the way back must not depend
        /// on what this catalogue holds today.
        private var hiddenAuthorsSection: some View {
            Section {
                Button {
                    showsHiddenAuthors = true
                } label: {
                    Label(.reachy("Hidden authors"), systemImage: AppModerationActions.hideSymbol)
                }
            } footer: {
                if model.hidesSomeApps {
                    Text(.reachy("Apps by authors you hid are left out of this list."))
                }
            }
        }

        private func row(for app: JSApp) -> some View {
            VStack(alignment: .leading) {
                Text(verbatim: [app.emoji, app.title].compactMap(\.self).joined(separator: " "))
                Text(verbatim: details(for: app))
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
        }

        /// Runtime facts about the Space, for a developer reading the screen.
        private func details(for app: JSApp) -> String {
            let sdk = switch app.sdk {
            case .static: "static"
            case let .server(name): name
            }
            var parts = [app.id, sdk]
            if !app.declaredScopes.isEmpty {
                parts.append("scopes: " + app.declaredScopes.joined(separator: " "))
            }
            return parts.joined(separator: " · ")
        }

        private func open(_ app: JSApp) {
            Task {
                guard let url = await model.embedURL(for: app, theme: colorScheme == .dark ? .dark : .light)
                else { return }
                openJSApp?(app, url: url)
            }
        }
    }
#endif
