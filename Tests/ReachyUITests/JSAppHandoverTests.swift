import AuthenticationServices
import Foundation
import HuggingFaceAuth
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// What a visit asks of the app around it: the narrow sign-in, and the robot on
/// central. No network and no browser: central's listing and the sign-in sheet are
/// stand-ins.
@MainActor
@Suite("JS app hand-over", .timeLimit(.minutes(1)))
struct JSAppHandoverTests {
    private static let hardwareID = "hw-handover"
    private static let app = JSApp(id: "someone/arcade", title: "Arcade")

    private final class Robot: RobotAPIClient, @unchecked Sendable {
        func handshake() async throws -> RobotConnection.Handshake {
            try await RobotConnection.Handshake(
                identity: RobotIdentity(
                    hardwareID: JSAppHandoverTests.hardwareID,
                    name: "kitchen",
                    daemonVersion: "1.16.0"
                ),
                status: daemonStatus()
            )
        }

        func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
            .preview(state: .running, wirelessVersion: false)
        }

        func wakeUp() async throws -> String {
            ""
        }

        func gotoSleep() async throws -> String {
            ""
        }
    }

    /// Answers each listing in turn, then repeats the last, and keeps the tokens that
    /// asked.
    private actor Central {
        private var answers: [[CentralRobot]]
        private(set) var tokens: [String?] = []

        init(_ answers: [[CentralRobot]]) {
            self.answers = answers
        }

        func robots(_ token: String?) -> [CentralRobot] {
            tokens.append(token)
            return answers.count > 1 ? answers.removeFirst() : answers[0]
        }
    }

    private struct Exchanger: HFTokenExchanging {
        let username: String

        func exchange(code _: String, verifier _: String) async throws -> HFToken {
            HFToken(accessToken: "hf_narrow")
        }

        func refreshing(_ token: HFToken) async throws -> HFToken {
            token
        }

        func username(for _: String) async throws -> String {
            username
        }
    }

    /// Gives the consent that only a person can give, or puts the sheet away.
    private struct Browser: HFWebAuthenticating {
        var isCancelled = false

        func authenticate(
            url: URL,
            callbackScheme _: String,
            presentingWindow _: ASPresentationAnchor?
        ) async throws -> URL {
            guard !isCancelled else { throw HFSignInModel.Cancelled() }
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "state" }?.value ?? ""
            return try #require(
                URL(string: "\(HFOAuthConfiguration.callbackScheme)://oauth-callback?code=c&state=\(state)")
            )
        }
    }

    private struct Rig {
        let session: RobotSession
        let account: HFAccount
        let central: Central
        let handover: JSAppHandover
    }

    private func rig(
        listings: [[CentralRobot]],
        browser: Browser = Browser(),
        browserUser: String = "fan"
    ) async -> Rig {
        let session = RobotSession { _ in throw ReachyKitError.notConnected }
        // The shared table is the developer's own, and it can hold thousands of robots.
        if let defaults = UserDefaults(suiteName: "JSAppHandoverTests") {
            session.knownRobots = KnownRobotStore(defaults: defaults)
        }
        await session.connect(using: Robot())
        let account = HFAccount(store: InMemoryHFTokenStore(token: HFToken(accessToken: "hf_account", username: "fan")))
        account.restore()
        let central = Central(listings)
        let handover = JSAppHandover(
            session: session,
            account: account,
            webAccount: HFAccount(
                configuration: HFOAuthConfiguration(
                    clientID: "client",
                    redirectURI: "\(HFOAuthConfiguration.callbackScheme)://oauth-callback",
                    scopes: HFOAuthConfiguration.reachyMiniWebApps.scopes
                ),
                store: InMemoryHFTokenStore(),
                exchanger: Exchanger(username: browserUser)
            ),
            browser: browser,
            pause: .zero,
            listing: { token in await central.robots(token()) }
        )
        handover.links.open = { _ in Robot() }
        return Rig(session: session, account: account, central: central, handover: handover)
    }

    private static let free = CentralRobot.preview(peerID: "peer-1", hardwareID: hardwareID)
    private static let busy = CentralRobot.preview(peerID: "peer-1", hardwareID: hardwareID, isBusy: true)

    /// The one rule that must never break: the account's token can rewrite every
    /// repository of its owner, and a page is a stranger's code.
    @Test("the page gets the narrow token, and never the account's")
    func narrowTokenOnly() async throws {
        let rig = await rig(listings: [[Self.busy]])

        #expect(await rig.handover.services.prepare(Self.app) == .done)

        #expect(await rig.central.tokens == ["hf_narrow"])
        let url = try #require(await rig.handover.services.address(Self.app))
        let fragment = try #require(url.fragment?.removingPercentEncoding)
        let encoded = try #require(fragment.split(separator: "=", maxSplits: 1).last)
        let credentials = try #require(Data(base64Encoded: String(encoded))
            .flatMap { String(data: $0, encoding: .utf8) })
        #expect(credentials.contains("hf_narrow"))
        #expect(credentials.contains("peer-1"))
        #expect(!credentials.contains("hf_account"))
    }

    @Test("a sign-in sheet put away says nothing")
    func cancelledSignIn() async {
        let rig = await rig(listings: [[Self.free]], browser: Browser(isCancelled: true))

        #expect(await rig.handover.services.prepare(Self.app) == .cancelled)
        #expect(await rig.handover.services.address(Self.app) == nil)
    }

    @Test("a browser signed in to another account is refused, and its token is not kept")
    func otherAccount() async {
        let rig = await rig(listings: [[Self.free]], browserUser: "somebody-else")

        guard case .failed = await rig.handover.services.prepare(Self.app) else {
            Issue.record("expected a refusal")
            return
        }
        #expect(await rig.central.tokens.isEmpty)
        #expect(await rig.handover.services.address(Self.app) == nil)
    }

    @Test("a robot that central does not list for the account is said, and nothing is lent")
    func notListed() async {
        let rig = await rig(listings: [[.preview(hardwareID: "another")]])

        guard case .failed = await rig.handover.services.prepare(Self.app) else {
            Issue.record("expected a refusal")
            return
        }
        #expect(!rig.session.isLent)
    }

    @Test("the loan ends the session before the link, and waits until central lists the robot free")
    func lendWaitsForCentral() async {
        let rig = await rig(listings: [[Self.busy], [Self.busy], [Self.free]])
        var wasLentAtDrop = false
        rig.handover.links.drop = { [session = rig.session] in wasLentAtDrop = session.isLent }

        #expect(await rig.handover.services.lend())

        #expect(wasLentAtDrop)
        #expect(await rig.central.tokens == ["hf_account", "hf_account", "hf_account"])
        #expect(rig.session.isLent)

        #expect(await rig.handover.services.takeBack())
        #expect(!rig.session.isLent)
    }

    @Test("a robot that stays busy is not taken back, and the gate says so")
    func staysBusy() async {
        let rig = await rig(listings: [[Self.busy]])

        #expect(await !rig.handover.services.lend())
        #expect(await !rig.handover.services.takeBack())

        guard case .connecting(.failed) = rig.session.phase else {
            Issue.record("expected the gate, got \(rig.session.phase)")
            return
        }
    }

    @Test("with nobody signed in the way back ends at once")
    func signedOutOnTheWayBack() async {
        let rig = await rig(listings: [[Self.free]])
        #expect(await rig.handover.services.lend())
        let asked = await rig.central.tokens.count

        rig.account.signOut()

        #expect(await !rig.handover.services.takeBack())
        #expect(await rig.central.tokens.count == asked)
        #expect(!rig.session.isLent)
    }
}
