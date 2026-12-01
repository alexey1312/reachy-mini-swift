import AuthenticationServices
import Foundation
import HuggingFaceAuth
import Observation
import ReachyKit

// The #159 prototype, which ships to nobody (ADR 0006).
#if DEBUG
    /// The #159 prototype's catalogue, its narrow sign-in, and the robot as central
    /// sees it through that sign-in — the three facts a hosted app needs before it can
    /// be opened, each shown on its own so a device run can say which one failed.
    ///
    /// **The narrow account is in memory only and belongs to this model** (ADR 0006).
    /// It is a second authorization of the same OAuth client for `openid profile`,
    /// never the account's own token, and it is gone when the screen is.
    ///
    /// **The list is strangers' work, so it carries guideline 1.2's three things**
    /// (ADR 0006, decision 4): the web apps' notice before anything is listed, and
    /// Report and Hide on every row. They are the Python store's (`AppModeration`),
    /// so an author hidden in one list is hidden in the other.
    @MainActor
    @Observable
    final class JSAppsPrototypeModel {
        enum Robot: Equatable {
            case unknown
            case resolving
            /// Central listed the robot, through the narrow token.
            case found(CentralRobot)
            /// Central answered, and this robot was not in the account's list.
            case notListed(count: Int)
            case failed(String)
        }

        let webAccount: HFAccount
        let moderation: AppModeration
        /// The whole catalogue, as Pollen's server sends it. A screen draws
        /// `visibleApps`.
        private(set) var apps: [JSApp] = []
        private(set) var catalogueError: String?
        private(set) var isLoadingCatalogue = false
        private(set) var robot: Robot = .unknown
        private(set) var authorizationError: String?
        private(set) var isAuthorizing = false

        private let catalogue: JSAppCatalogue
        private let browser: any HFWebAuthenticating

        /// `moderation` is `nil` rather than a defaulted value, for `AppStoreModel`'s
        /// reason: a main-actor default fails the `Apps/` build.
        init(
            catalogue: JSAppCatalogue = JSAppCatalogue(),
            browser: (any HFWebAuthenticating)? = nil,
            webAccount: HFAccount? = nil,
            moderation: AppModeration? = nil
        ) {
            self.catalogue = catalogue
            self.browser = browser ?? WebAuthenticationBrowser()
            self.webAccount = webAccount ?? HFAccount(
                configuration: .reachyMiniWebApps,
                store: InMemoryHFTokenStore()
            )
            self.moderation = moderation ?? AppModeration()
        }

        /// Whether the list shows the web apps' notice instead of anything else.
        ///
        /// The notice comes before the sign-in as well as before the apps: it is what
        /// tells the reader that a web app receives one.
        var showsCommunityNotice: Bool {
            !moderation.hasAccepted(.webApps)
        }

        /// The apps the list draws: none before the agreement, and none by an author
        /// the reader hid.
        ///
        /// **The notice is part of this list, unlike in the Python store.** There it
        /// stays out of `visibleApps` so that every store test need not agree first.
        /// Here a screen can draw a row only through this property, so no stranger's
        /// app reaches the screen before the agreement, whatever the screen forgets.
        var visibleApps: [JSApp] {
            guard !showsCommunityNotice else { return [] }
            return apps.filter { !moderation.isHidden($0) }
        }

        /// Whether hiding is what took apps out of the list — the cue for the
        /// sentence that says so, beside the way back to the hidden authors.
        var hidesSomeApps: Bool {
            !showsCommunityNotice && apps.contains { moderation.isHidden($0) }
        }

        var isAuthorized: Bool {
            if case .signedIn = webAccount.state {
                true
            } else {
                false
            }
        }

        func loadCatalogue() async {
            isLoadingCatalogue = true
            defer { isLoadingCatalogue = false }
            do {
                apps = try await catalogue.apps()
                catalogueError = nil
            } catch {
                guard let message = RobotSession.message(for: error) else { return }
                catalogueError = message
            }
        }

        /// The second authorization: same client, `openid profile` only.
        func authorize(hardwareID: String?, presentingWindow: ASPresentationAnchor? = nil) async {
            authorizationError = nil
            isAuthorizing = true
            defer { isAuthorizing = false }
            do {
                let url = try webAccount.beginSignIn()
                let callback = try await browser.authenticate(
                    url: url,
                    callbackScheme: HFOAuthConfiguration.callbackScheme,
                    presentingWindow: presentingWindow
                )
                await webAccount.completeSignIn(callback: callback)
                if case let .failed(reason) = webAccount.state {
                    authorizationError = reason
                    return
                }
            } catch is HFSignInModel.Cancelled {
                webAccount.signOut()
                return
            } catch {
                webAccount.signOut()
                authorizationError = error.localizedDescription
                return
            }
            await resolveRobot(hardwareID: hardwareID)
        }

        /// Asks central for the account's robots **with the narrow token** — which is
        /// the measurement: a listing here is central accepting a token that can do
        /// nothing else.
        func resolveRobot(hardwareID: String?) async {
            guard isAuthorized else { return }
            robot = .resolving
            let account = webAccount
            let relay = CentralRelayClient { await account.currentToken() }
            do {
                let robots = try await relay.robots()
                if let hardwareID, let match = robots.first(where: { $0.hardwareID == hardwareID }) {
                    robot = .found(match)
                } else {
                    robot = .notListed(count: robots.count)
                }
            } catch {
                robot = .failed(error.localizedDescription)
            }
        }

        /// The address to open `app` at, or `nil` until the token and the robot are
        /// both in hand.
        func embedURL(for app: JSApp, theme: JSAppEmbed.Theme) async -> URL? {
            guard case let .found(robot) = robot,
                  let token = await webAccount.currentToken(),
                  let userName = webAccount.username
            else { return nil }
            let credentials = JSAppEmbed.Credentials(
                hfToken: token,
                userName: userName,
                robotPeerID: robot.peerID,
                robotHardwareID: robot.hardwareID,
                signalingURL: CentralRelayClient.defaultBaseURL,
                theme: theme,
                appName: app.title
            )
            return try? JSAppEmbed.url(for: app, credentials: credentials)
        }
    }

    extension JSAppsPrototypeModel {
        /// Parked in one state, for a preview: nothing is fetched, nobody signs in,
        /// and the reader's own choices are not read (`AppModeration.preview`).
        ///
        /// A signed-in account is restored from a token held in memory, the way
        /// `HFSignInModel.preview` builds one, so `isAuthorized` and the user name
        /// are what a real authorization leaves behind.
        static func preview(
            apps: [JSApp] = JSApp.previewCatalogue,
            isLoadingCatalogue: Bool = false,
            catalogueError: String? = nil,
            signedInAs username: String? = "reachy-fan",
            robot: Robot = .found(.preview()),
            authorizationError: String? = nil,
            moderation: AppModeration? = nil
        ) -> JSAppsPrototypeModel {
            let token = username.map { HFToken(accessToken: "hf_preview", username: $0) }
            let account = HFAccount(configuration: .reachyMiniWebApps, store: InMemoryHFTokenStore(token: token))
            account.restore()
            let model = JSAppsPrototypeModel(webAccount: account, moderation: moderation ?? .preview())
            model.apps = apps
            model.isLoadingCatalogue = isLoadingCatalogue
            model.catalogueError = catalogueError
            model.robot = robot
            model.authorizationError = authorizationError
            return model
        }
    }
#endif
