import AuthenticationServices
import Foundation
import HuggingFaceAuth
import ReachyDesign
import ReachyKit

/// What a visit to a web app asks of the rest of the app: the narrow sign-in, the
/// robot on central, the app that holds the robot, and the relay session that ends
/// and comes back (`JSAppVisit`, ADR 0006).
///
/// The root owns it, because lending the robot ends the connection and everything
/// below the root belongs to a connection.
///
/// **Two accounts, and only the narrow one goes to a page.** `account` is the app's
/// own, and it asks central when the robot is free. `webAccount` is a second
/// authorization of the same OAuth client for `openid profile`. It lives in memory,
/// for as long as the app runs or the account stays signed in.
@MainActor
final class JSAppHandover {
    /// The relay link is the root's state, so the root fills these in.
    struct Links {
        /// Drops the link under a session that ended.
        var drop: @MainActor () -> Void = {}
        /// Opens a new link to the robot and answers the client that speaks over it.
        var open: @MainActor (CentralRobot) -> (any RobotAPIClient)? = { _ in nil }
    }

    /// Asks central for the robots that a token may see.
    typealias Listing = @Sendable (_ token: @escaping @Sendable () async -> String?) async throws -> [CentralRobot]

    var links = Links()
    var theme = JSAppEmbed.Theme.light
    /// The window of the tap, for the sign-in sheet (`WindowSceneHandle`).
    var presentingWindow: @MainActor () -> ASPresentationAnchor? = { nil }

    private let session: RobotSession
    private let account: HFAccount
    private let webAccount: HFAccount
    private let browser: any HFWebAuthenticating
    private let listing: Listing
    private let pause: Duration
    /// The robot that the page is sent to, as central listed it last.
    private var robot: CentralRobot?

    /// How many times central is asked for a free robot, one second apart. Counted
    /// rather than timed: the system stops this app's clocks in the background, and a
    /// deadline that passed there would give the robot up without one question.
    private static let attempts = 20
    private static let listingTimeout: TimeInterval = 5

    init(
        session: RobotSession,
        account: HFAccount,
        webAccount: HFAccount? = nil,
        browser: (any HFWebAuthenticating)? = nil,
        pause: Duration = .seconds(1),
        listing: Listing? = nil
    ) {
        self.session = session
        self.account = account
        self.webAccount = webAccount ?? HFAccount(
            configuration: .reachyMiniWebApps,
            store: InMemoryHFTokenStore()
        )
        self.browser = browser ?? WebAuthenticationBrowser()
        self.pause = pause
        self.listing = listing ?? { token in
            try await CentralRelayClient(token: token).robots(timeout: Self.listingTimeout)
        }
    }

    var services: JSAppVisitHost.Services {
        JSAppVisitHost.Services(
            prepare: { [self] _ in await prepare() },
            check: { [self] in await check() },
            stop: { [self] name in await stop(name) },
            lend: { [self] in await lend() },
            takeBack: { [self] in await takeBack() },
            address: { [self] app in await address(of: app) },
            forgetSignIn: { [self] in forgetSignIn() }
        )
    }

    private var hardwareID: String? {
        session.connectedIdentity?.hardwareID
    }

    // MARK: - Before the page

    private func prepare() async -> JSAppVisit.Answer {
        guard session.connectedIdentity != nil else {
            return .failed(String(localized: .reachy("No robot connected")))
        }
        guard let hardwareID else {
            return .failed(String(localized: .reachy("This robot has no remote access")))
        }
        let answer = await signIn()
        guard answer == .done else { return answer }
        do {
            let robots = try await listing { [webAccount] in await webAccount.currentToken() }
            guard let match = robots.first(where: { $0.hardwareID == hardwareID }) else {
                return .failed(String(localized: .reachy("Hugging Face does not list this robot for your account.")))
            }
            robot = match
            return .done
        } catch {
            return Self.answer(to: error)
        }
    }

    private func signIn() async -> JSAppVisit.Answer {
        if case .signedIn = webAccount.state {
            return .done
        }
        do {
            let callback = try await browser.authenticate(
                url: webAccount.beginSignIn(),
                callbackScheme: HFOAuthConfiguration.callbackScheme,
                presentingWindow: presentingWindow()
            )
            await webAccount.completeSignIn(callback: callback)
        } catch is HFSignInModel.Cancelled {
            webAccount.signOut()
            return .cancelled
        } catch {
            webAccount.signOut()
            return Self.answer(to: error)
        }
        if case let .failed(reason) = webAccount.state {
            webAccount.signOut()
            return .failed(reason)
        }
        // The browser can be signed in to another account. That one may not see this
        // robot, and the page would get a name that this app never showed.
        guard webAccount.username == account.signedInUsername else {
            webAccount.signOut()
            return .failed(String(localized: .reachy(
                "The browser is signed in to another Hugging Face account. Sign in there with the account of this app."
            )))
        }
        return .done
    }

    private func check() async -> JSAppVisit.Check {
        do {
            return try await JSAppVisit.Check(
                runningApp: session.appForHandover(),
                isRelayed: session.isRemote
            )
        } catch {
            guard let message = RobotSession.message(for: error) else { return .cancelled }
            return .failed(message)
        }
    }

    private func stop(_ name: String?) async -> JSAppVisit.Answer {
        do {
            return try await session.stopRunningAppAndWait(stopping: name)
                ? .done
                : .failed(String(localized: .reachy("The app on the robot did not stop in time.")))
        } catch {
            return Self.answer(to: error)
        }
    }

    private func address(of app: JSApp) async -> URL? {
        guard let robot, let token = await webAccount.currentToken(), let userName = webAccount.username else {
            return nil
        }
        return try? JSAppEmbed.url(for: app, credentials: JSAppEmbed.Credentials(
            hfToken: token,
            userName: userName,
            robotPeerID: robot.peerID,
            robotHardwareID: robot.hardwareID,
            signalingURL: CentralRelayClient.defaultBaseURL,
            theme: theme,
            appName: app.title
        ))
    }

    private func forgetSignIn() {
        webAccount.signOut()
        robot = nil
    }

    // MARK: - The loan

    /// The session first, then the link under it: a link that drops under a session
    /// that is still up reads as a robot that stopped answering.
    private func lend() async -> Bool {
        guard !Task.isCancelled, session.lend() else { return false }
        links.drop()
        guard let free = await freeRobot() else { return false }
        // Its peer id can be a new one since the sign-in.
        robot = free
        return true
    }

    private func takeBack() async -> Bool {
        guard session.isLent else { return session.isConnected }
        guard let free = await freeRobot(), let client = links.open(free) else {
            session.failToTakeBack(String(localized: .reachy(
                "Hey Reachy could not connect to the robot again after the web app."
            )))
            return false
        }
        return await session.takeBack(using: client)
    }

    /// The robot as central lists it once nobody holds it. A listing that fails
    /// concludes nothing and is asked again, unless nobody is signed in to ask.
    private func freeRobot() async -> CentralRobot? {
        for _ in 0 ..< Self.attempts {
            guard !Task.isCancelled, account.signedInUsername != nil, let hardwareID else { return nil }
            let robots = try? await listing { [account] in await account.currentToken() }
            if let free = robots?.first(where: { $0.hardwareID == hardwareID && !$0.isBusy }) {
                return free
            }
            try? await Task.sleep(for: pause)
        }
        return nil
    }

    private static func answer(to error: any Error) -> JSAppVisit.Answer {
        if error is CentralRelayClient.Failure {
            return .failed(YourReachiesModel.describe(error))
        }
        guard let message = RobotSession.message(for: error) else { return .cancelled }
        return .failed(message)
    }
}

private extension RobotSession {
    var isConnected: Bool {
        if case .connected = phase {
            true
        } else {
            false
        }
    }
}
