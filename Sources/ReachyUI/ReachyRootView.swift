import HuggingFaceAuth
import ReachyKit
import ReachyMedia
import SwiftUI

/// Entry point for the shared UI. It owns what outlives a screen — the session,
/// the account and its robot list, the viewport, the running-app dock and the
/// router — and chooses between connecting and being connected, with the first run
/// standing in for the latter while a relayed robot reads as never woken.
///
/// The tab bar lives below this rather than in the app target because every tab
/// shares one `RobotSession` and one `ViewportModel`. The app target's own
/// developer screen is injected and handed to Settings, so it keeps owning that
/// screen without a tab or a nested tab bar.
public struct ReachyRootView<Developer: View>: View {
    @State private var session: RobotSession
    @State private var viewport: ViewportModel
    /// Where that viewport is drawn. It outlives the shell for the same reason the
    /// viewport does — a corner the user chose must survive a network blip — and it
    /// is read by the lifecycle, which is above the shell.
    @State private var floating: FloatingViewportModel
    /// One Hugging Face session for the whole app, restored from the Keychain on
    /// launch and handed down through the environment — the account outlives any
    /// one robot connection, and several screens read it.
    @State private var hfAccount: HFAccount
    /// The account's robot list, held here rather than built by the sheet that
    /// shows it.
    ///
    /// A `.sheet` content closure is re-run on **every** update of the view it
    /// hangs off, so a model constructed inside one is replaced by a fresh, empty
    /// one each time. This body reads `session.phase`, and the candidate sweep
    /// walks it `idle → handshaking → idle` every 10 s while the gate is up — so
    /// the list of robots the user was reading was replaced within seconds by a
    /// model that had never asked central anything, and `.task` does not get a
    /// second turn to ask again.
    @State private var remoteRobots: YourReachiesModel
    @State private var runningApp: RunningAppModel
    @State private var router: ReachyRouter
    /// Held for as long as the remote session is: dropping it would close the peer
    /// connection the session is talking over.
    @State private var remoteLink: RemoteRobotLink?
    /// Frames the two-way session as a system call (issue #78). Owned here
    /// because a call outlives tab changes and the shell itself — its keep-alive
    /// is read by the lifecycle, which is above the shell. Constructing it is
    /// inert: the LiveCommunicationKit manager only exists from the first call.
    @State private var call: RobotCallController
    /// What the gate's rail is showing. Owned here rather than by the gate because
    /// the fork below is what destroys the gate, and this is what defers that fork.
    @State private var progress: ConnectProgressModel
    /// The robot's own data channel on the LAN, opened during a connect to read its
    /// first wake-up flag and kept while the first run it found is on screen (#169).
    @State private var firstRunLAN: FirstRunLANLink
    /// The visit to a web app, and what it asks of the app around it. Owned here
    /// because a visit over the relay ends the connection that the shell belongs to
    /// (`RootJSApps`).
    @State private var webAppVisit: JSAppVisitHost
    @State private var webAppHandover: JSAppHandover
    #if os(iOS) || os(visionOS)
        /// The scene this root is drawn in. One per root, because each window of the
        /// app is a root of its own (`WindowSceneHandle` says why the app cannot ask
        /// `UIApplication` instead).
        @State private var windowScene = WindowSceneHandle()
    #endif

    private let developer: Developer

    @MainActor
    public init(@ViewBuilder developer: () -> Developer) {
        self.init(session: RobotSession(), developer: developer)
    }

    /// Internal so previews can park the root in a phase a real connection would have to reach.
    @MainActor
    init(
        session: RobotSession,
        viewport: ViewportModel = ViewportModel(),
        floating: FloatingViewportModel? = nil,
        hfAccount: HFAccount? = nil,
        remoteRobots: YourReachiesModel? = nil,
        runningApp: RunningAppModel? = nil,
        tab: ReachyRouter.Tab = .robot,
        remoteLink: RemoteRobotLink? = nil,
        progress: ConnectProgressModel? = nil,
        call: RobotCallController? = nil,
        webAppVisit: JSAppVisitHost? = nil,
        @ViewBuilder developer: () -> Developer
    ) {
        _session = State(initialValue: session)
        _call = State(initialValue: call ?? RobotCallController())
        _progress = State(initialValue: progress ?? ConnectProgressModel(initialPhase: session.phase))
        _viewport = State(initialValue: viewport)
        _floating = State(initialValue: floating ?? FloatingViewportModel())
        _runningApp = State(initialValue: runningApp ?? RunningAppModel())
        _router = State(initialValue: ReachyRouter(tab: tab))
        _remoteLink = State(initialValue: remoteLink)
        // Handed to this session alone: a later init's session is thrown away by `@State`,
        // and so is the link built beside it, so the pair always matches.
        let firstRunLAN = FirstRunLANLink()
        _firstRunLAN = State(initialValue: firstRunLAN)
        session.firstRunServices.openLANChannel = { address in await firstRunLAN.open(address) }
        session.openEncryptedConversation = { address in
            await EncryptedConversationLink.open(address, runningCamera: viewport.cameraSession)
        }
        let account = hfAccount ?? HFAccount(store: KeychainHFTokenStore())
        _hfAccount = State(initialValue: account)
        let handover = JSAppHandover(session: session, account: account)
        _webAppHandover = State(initialValue: handover)
        _webAppVisit = State(initialValue: webAppVisit ?? JSAppVisitHost(services: handover.services))
        _remoteRobots = State(initialValue: remoteRobots ?? Self.yourReachies(for: account))
        self.developer = developer()
    }

    /// Central, authenticated with this app's own Hugging Face session — which is
    /// the only thing that makes a robot visible to its owner and to nobody else.
    @MainActor
    private static func yourReachies(for account: HFAccount) -> YourReachiesModel {
        YourReachiesModel(
            listing: CentralRelayClient { [account] in await account.currentToken() },
            // `.needsReauth` also carries a username, so the state is the question,
            // not whether a name is known.
            isSignedIn: { [account] in
                if case .signedIn = account.state {
                    true
                } else {
                    false
                }
            },
            // The robots this device saw listed, kept per account so that a robot
            // that is off is shown as offline rather than not at all.
            account: { [account] in account.username },
            memory: RelayRobotStore()
        )
    }

    public var body: some View {
        // A container of its own, and not a `Group`. A `Group` hands the modifiers below to
        // whichever branch is up, and on iOS 27.3 SwiftUI then kept the gate on screen after
        // this body had already answered with the shell. No snapshot shows that, because
        // none crosses the line: `test:smoke` does.
        ZStack {
            if isConnectedEnough, session.offersFirstRun {
                // In place of the shell, not over it: the robot stays asleep until the
                // run wakes it, and only the shell carries Wake up buttons (#169).
                FirstRunFlow(session: session, remoteLink: session.isRemote ? remoteLink : firstRunLAN.link)
            } else if isConnectedEnough {
                ReachyTabShell(
                    session: session,
                    viewport: viewport,
                    floating: floating,
                    runningApp: runningApp,
                    router: router,
                    remoteLink: remoteLink,
                    call: call,
                    findRobot: findRobotButtonTapped
                )
            } else {
                ConnectGate(session: session, router: router, progress: progress)
            }
        }
        // Opacity and nothing geometric. Crossing this line throws the whole tree
        // below it away along with its `@State`, which is right — a new robot
        // deserves a fresh app list — but it means there is no shared geometry for
        // a matched transition to move between.
        .transition(.opacity)
        // What the Robot menu acts on: the session once the gate is down, and
        // nothing while it is up, so the menu greys itself out rather than sending
        // a command to a robot that is not there. The same while a web app has it.
        .focusedSceneValue(\.robotSession, isConnectedEnough && !webAppVisit.isVisiting ? session : nil)
        // One tick as the gate falls away. The wait can be a minute of spinner, and a
        // screen changing under a thumb is easy to miss on a phone already halfway
        // back into a pocket.
        .sensoryFeedback(.success, trigger: isConnectedEnough) { wasConnected, isConnected in
            !wasConnected && isConnected
        }
        .environment(\.reachyDeveloperScreen) { [developer] in AnyView(developer) }
        .environment(runningApp)
        .environment(hfAccount)
        .environment(router)
        .modifier(
            RootSheets(
                session: session,
                hfAccount: hfAccount,
                remoteRobots: remoteRobots,
                router: router,
                connect: connectRemotely
            )
        )
        .modifier(
            RootRobotCheck(
                session: session,
                router: router,
                hfAccount: hfAccount,
                remoteLink: remoteLink
            )
        )
        .modifier(
            RootJSApps(
                session: session,
                hfAccount: hfAccount,
                host: webAppVisit,
                handover: webAppHandover,
                links: JSAppHandover.Links(drop: stopRemoteLink) { openRemoteLink(to: $0).client }
            )
        )
        #if DEBUG
        // The tree an agent reads, for a run started with `--reachy-introspect`.
        .modifier(RootIntrospection(session: session, router: router, progress: progress))
        #endif
        .modifier(
            RootLifecycle(
                session: session,
                viewport: viewport,
                floating: floating,
                hfAccount: hfAccount,
                remoteRobots: remoteRobots,
                runningApp: runningApp,
                router: router,
                call: call,
                remoteLink: $remoteLink
            )
        )
        // Over the relay: a check when the app comes back, and a hang-up when it ends.
        .modifier(RootRelayUpkeep(remoteLink: remoteLink))
        .modifier(RootFirstRunLink(session: session, lan: firstRunLAN))
        .modifier(
            RootCallLifecycle(
                session: session,
                viewport: viewport,
                router: router,
                call: call,
                remoteLink: remoteLink
            )
        )
        // The app's own record of its connection, read on Settings › Advanced. On the
        // LAN the first run's camera step has a link of its own, and its stall counts too.
        .modifier(
            RootIncidentFeed(
                session: session,
                viewport: viewport,
                link: remoteLink ?? (session.offersFirstRun ? firstRunLAN.link : nil),
                journal: .shared
            )
        )
        // Outermost, so that the sheets above see it as well.
        #if os(iOS) || os(visionOS)
        .readsWindowScene(into: windowScene)
        #endif
    }

    /// The fork the old `robotTab` made, with one condition added. `.unreachable`
    /// stays on the shell side deliberately: a network blip must not pull the tab
    /// bar out from under a finger, and the robot screen already says so in place.
    ///
    /// **The progress checks only ever delay.** The displayed phase must first catch
    /// `.connected`, otherwise the child observing the transition could be removed
    /// before it sees it. `holdsGate` then keeps that final frame visible for its
    /// dwell. The model releases on a ceiling that depends on nothing (`maxHold`),
    /// so no state it can reach keeps the reader out of a connected app; and at
    /// `dwell: .zero` it never holds at all, which is why every reference image
    /// behaves exactly as it did before this existed. `.unreachable` bypasses both:
    /// a later network blip belongs to the shell and must never resurrect the gate.
    private var isConnectedEnough: Bool {
        progress.releasesGate(for: session.phase)
    }

    /// Opens the relay session first, then hands the session a client that speaks
    /// over it. `start()` only begins asking central for a session — nothing has
    /// reached the robot yet, and the control channel's own deadline is what bounds
    /// the wait if it never answers.
    private func connectRemotely(to robot: CentralRobot) {
        router.showsRemoteRobots = false
        let link = openRemoteLink(to: robot)
        router.tab = .robot
        Task { await session.connect(using: link.client) }
    }

    private func openRemoteLink(to robot: CentralRobot) -> RemoteRobotLink {
        stopRemoteLink()
        let link = RemoteRobotLink(
            robot: robot,
            relay: CentralRelayClient { [hfAccount] in await hfAccount.currentToken() }
        )
        remoteLink = link
        // Before the start, so a mute kept from the last robot holds from the first sound.
        link.camera.setRobotAudioMuted(viewport.isRobotAudioMuted)
        link.start()
        return link
    }

    private func stopRemoteLink() {
        remoteLink?.stop()
        remoteLink = nil
    }

    private func findRobotButtonTapped() {
        if session.isRemote {
            session.disconnect()
        }
        router.tab = .robot
    }
}
