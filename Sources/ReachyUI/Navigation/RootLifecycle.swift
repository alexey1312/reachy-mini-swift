import CoreSpotlight
import HuggingFaceAuth
import ReachyDesign
import ReachyKit
import ReachyMedia
import ReachySimulator
import SwiftUI

/// Every effect the root runs, in one place — except the call framing's, which
/// have a modifier of their own (`RootCallLifecycle`): this body spent its last
/// point of cyclomatic budget long ago.
///
/// Applied with `.modifier(_:)` rather than through a `View` extension like its
/// neighbours: the cluster needs eight collaborators, and a helper taking eight
/// arguments is a SwiftLint violation while a memberwise initialiser is not.
struct RootLifecycle: ViewModifier {
    let session: RobotSession
    let viewport: ViewportModel
    let floating: FloatingViewportModel
    let hfAccount: HFAccount
    let remoteRobots: YourReachiesModel
    let runningApp: RunningAppModel
    /// Owned here rather than injected: nothing else reads it, and it holds one
    /// belief (what is on the Lock Screen) that must not be rebuilt per redraw.
    @State private var runningAppActivity = RunningAppActivityController()
    let router: ReachyRouter
    /// Read for one bit: an active call keeps the stream alive off-screen.
    let call: RobotCallController
    @Binding var remoteLink: RemoteRobotLink?

    /// A `let` with a value, so it stays out of the memberwise initialiser and the
    /// eighth collaborator does not reach the call site. Nothing injects it: the
    /// scene delegate that fills it is built by UIKit, and what is worth asserting
    /// lives in `QuickActionInbox` rather than in a `ViewModifier`.
    private let quickActions = QuickActionInbox.shared

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.reachyPreviewMode) private var previewMode

    func body(content: Content) -> some View {
        content
            .task {
                guard !previewMode else { return }
                hfAccount.restore()
                ReachyQuickAction.install()
                // Here rather than in `ReachyMiniApp.init` for the reason the line
                // above is: both write into a system index off the app's one
                // catalogue, and both must stay behind `previewMode` so a snapshot
                // run and the storybook do not file rows for the simulator.
                await ReachySpotlightIndex.indexIfNeeded()
            }
            // The robot's own apps and moves, as entities rather than destinations —
            // `ReachyEntityIndex` explains the difference. Keyed on both halves so
            // one effect covers connecting, switching robots, and coming back to the
            // app after something was installed: the list is content-stamped, so a
            // run that finds nothing changed costs two small reads and stops.
            .task(id: entityIndexTrigger) {
                guard !previewMode, scenePhase == .active else { return }
                await ReachyEntityIndex.indexIfNeeded(robotID: connectedRobotID)
            }
            .task(id: scenePhase) {
                await sceneChanged()
            }
            // `initial: true` because a cold launch fills the inbox in
            // `scene(_:willConnectTo:)`, before this body has ever run — and the
            // connection is in the trigger because that command arrived before any
            // robot did, and runs when one connects if it has not expired meanwhile.
            .onChange(of: quickActionTrigger, initial: true) { _, _ in
                guard !previewMode else { return }
                runQuickAction()
            }
            .onChange(of: hfAccount.state, initial: true) { _, _ in
                guard !previewMode else { return }
                remoteRobots.accountChanged()
            }
            .task(id: viewportTarget) {
                guard !previewMode else { return }
                if let viewportTarget {
                    viewport.attach(to: viewportTarget)
                } else {
                    viewport.detach()
                }
            }
            .onChange(of: viewportIsOnScreen, initial: true) { _, onScreen in
                guard !previewMode else { return }
                viewport.setActive(onScreen)
            }
            .onChange(of: keepsRemoteLinkAlive) { _, keepAlive in
                guard !keepAlive else { return }
                stopRemoteLink()
            }
            .onOpenURL { url in
                // Only a destination this app owns. The OAuth callback shares this
                // scheme and belongs to the sign-in session, so `ReachyDeepLink`
                // refuses it rather than landing the user on a tab mid-authorisation.
                guard let target = ReachyDeepLink.Target(url: url) else { return }
                follow(target)
            }
            // A tapped Spotlight row. Its identifier *is* the deep link, so it lands
            // exactly where a widget's tap does — the `.runningApp` completion
            // included, which no row asks for today and one added later would get
            // without this having to be remembered.
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let link = ReachySpotlightIndex.destination(for: activity) else { return }
                follow(link)
            }
            // Advertised only while a robot is connected — an activity pointing at nothing
            // is Dock noise. SwiftUI re-runs the closure on tab and phase changes, so the
            // advertisement tracks both without extra wiring.
            .userActivity(ReachyHandoff.activityType, isActive: connectedRobotID != nil) { activity in
                publishHandoff(into: activity)
            }
            .onContinueUserActivity(ReachyHandoff.activityType) { activity in
                continueHandoff(activity)
            }
            .widgetReload(session: session, isPreview: previewMode)
            // The second half of the same idea, and it cannot be folded into that one:
            // a transition beginning moves neither `isAwake` nor the running app, so
            // `RobotWidgetFacts` never changes and the marker the widget renders
            // instead of the reading would never be written.
            .powerTransitionMirror(session: session, isPreview: previewMode)
            // The Live Activity, driven off one `Equatable` value for the same reason
            // `widgetReload` is: keyed into a `.task(id:)`, the work follows the fact
            // rather than accompanying it. It lives here and not on the dock's own
            // modifier because that one unmounts when the shell gives way to the
            // connect gate — which is exactly the disconnect the card has to be torn
            // down on.
            .task(id: activityFacts) {
                await syncRunningAppActivity()
            }
    }

    /// Behind a method rather than inline in the `.task`, and not for tidiness: the
    /// guard is a branch, and `body` was already at SwiftLint's cyclomatic limit.
    private func syncRunningAppActivity() async {
        guard !previewMode else { return }
        await runningAppActivity.sync(activityFacts)
    }

    /// Everything the card's decisions turn on, assembled from the session and the
    /// dock's policy layer. Nothing is read from a store: both halves are already
    /// observable, so a change to either re-keys the effect above.
    private var activityFacts: RunningAppActivityFacts {
        let status = runningApp.visibleStatus(for: session)
        return RunningAppActivityFacts(
            status: status,
            robotID: session.connectedIdentity?.deduplicationKey,
            robotName: session.connectedIdentity?.name,
            isReachable: runningApp.isReachable(session),
            wedged: runningApp.wedged != nil,
            actionFailure: runningApp.lastError,
            // A relay session answers `nil`, and an intent can only dial a LAN
            // address — so this is what decides whether the card draws a Stop.
            hasLocalAddress: session.address != nil,
            isRestarting: session.isRestartingApp,
            isActive: scenePhase == .active
        )
    }

    /// Every phase, not only activation.
    ///
    /// The job notification centre's entire decision is "is the reader looking at
    /// this right now", so the transition *away* matters at least as much as the one
    /// back — and it is the only thing in this file that cares about `.background`.
    /// It is also where authorization is re-read, because coming back from Settings
    /// is a scene-phase change by definition and there is no other moment the answer
    /// can have changed.
    private func sceneChanged() async {
        guard !previewMode else { return }
        // `sceneActivated()` first, and the order is load-bearing. Reading the
        // notification authorization is a cross-process call; ahead of this it would
        // delay the move-activity refresh on every transition, and a phase flip while
        // it was outstanding would cancel the whole task before the refresh ever ran.
        await sceneActivated()
        await JobNotificationCenter.shared.sceneBecame(active: scenePhase == .active)
    }

    /// A move outlives this process being put away, and the poll that notices one
    /// ending does not — it sleeps with the app. So a screen locked mid-dance comes
    /// back offering Stop over a move the daemon has already forgotten, and that
    /// Stop is a 500; the music is worse, because a recorded move's audio is a
    /// daemon task only this client ever stops.
    ///
    /// It belongs to the root rather than to the Moves screen for the reason the
    /// dance itself does: the robot owns the move, and a track playing over a robot
    /// that has stopped dancing is audible from every tab — including the four this
    /// effect would never run on if it hung off the one showing it.
    ///
    /// A body of its own only because the guard costs `body` its last point of
    /// cyclomatic budget; `runQuickAction` is here for the same reason.
    ///
    /// The iCloud nudge shares the trigger: KVS syncs on its own schedule, and scene
    /// activation is the one moment the app can ask it to hurry.
    private func sceneActivated() async {
        guard !previewMode, scenePhase == .active else { return }
        CloudSettingsMirror.shared?.synchronize()
        await session.refreshMoveActivity()
    }

    /// The receive rules live on `ReachyHandoff`. The router outlives the gate/shell
    /// fork, so a tab set while the gate is up survives until the sweep connects. A body
    /// of its own for the reason `sceneActivated` is one: `body` has no cyclomatic
    /// budget left for the guard.
    private func continueHandoff(_ activity: NSUserActivity) {
        guard let payload = ReachyHandoff.payload(for: activity) else { return }
        router.tab = payload.tab
    }

    /// The advertised activity: the selected tab, on the robot the shell is showing.
    /// `.unreachable` still advertises — the shell is up, and the receiving device may
    /// be the one that can reach the robot.
    private func publishHandoff(into activity: NSUserActivity) {
        switch session.phase {
        case let .connected(identity), let .unreachable(identity), let .lent(identity):
            ReachyHandoff.publish(tab: router.tab, identity: identity, into: activity)
        case .idle, .connecting:
            break
        }
    }

    /// What makes the entity index re-check itself, in one `Equatable` value.
    ///
    /// The scene phase is in here rather than in a second modifier because
    /// "something was installed while the app was in the background" is the case a
    /// connect-only trigger misses, and it is the ordinary one — the widget and
    /// Shortcuts both start apps without this process running.
    private struct EntityIndexTrigger: Equatable {
        let robotID: String?
        let isActive: Bool
    }

    private struct QuickActionTrigger: Equatable {
        let pending: QuickActionInbox.Pending?
        let isConnected: Bool
    }

    private var quickActionTrigger: QuickActionTrigger {
        QuickActionTrigger(pending: quickActions.pending, isConnected: isConnected)
    }

    private var entityIndexTrigger: EntityIndexTrigger {
        EntityIndexTrigger(robotID: connectedRobotID, isActive: scenePhase == .active)
    }

    /// The identity behind the current phase. `RobotSession` keeps its own copy of
    /// this for its caches, and it is not `public` — a screen that needs the robot's
    /// key derives it the same way `SettingsScreen` and `RobotScreen` do.
    private var connectedRobotID: String? {
        switch session.phase {
        case let .connected(identity), let .unreachable(identity), let .lent(identity): identity.deduplicationKey
        case .idle, .connecting: nil
        }
    }

    /// Selecting the tab is `ReachyRouter`'s; whatever a link has to *do* on arrival
    /// is the caller's, and there are two callers now.
    private func follow(_ link: ReachyDeepLink) {
        follow(ReachyDeepLink.Target(destination: link))
    }

    /// The same, for an arrival that names *which* thing it is about — an entity's
    /// URL, which is what `OpenIntent` opens and what a Spotlight entity row carries.
    ///
    /// The identifier is filed rather than acted on: `AppStoreModel` lives in
    /// `ReachyTabShell`, one level below this, and resolving an id to a row can need
    /// a catalogue that has not loaded. An identifier on a destination that has no
    /// use for one is ignored, not refused — the tab is still where the reader
    /// asked to go.
    private func follow(_ target: ReachyDeepLink.Target) {
        router.follow(target.destination)
        if case .runningApp = target.destination {
            runningApp.requestExpansion(for: session)
        }
        if case .apps = target.destination, let id = target.identifier {
            AppStoreRequestInbox.shared.receive(appID: id)
        }
    }

    /// Both the geometry and the state routes sit behind the backend, so a link
    /// alone is not enough to show anything.
    ///
    /// Over the relay the camera is the peer connection `RemoteRobotLink` already
    /// holds — the same one carrying the commands — rather than one this view would
    /// dial. Reading `session.address` here is what used to make the Live tab
    /// impossible to reach from outside the robot's network.
    private var viewportTarget: ViewportModel.Source? {
        RootViewportTarget.source(session: session, remoteLink: remoteLink)
    }

    /// The single lever for battery: nothing streams unless the viewport is the
    /// thing the user is actually looking at — and a sleeping robot is never that,
    /// however visible the tab is.
    ///
    /// Two ways of being looked at now, not one. The floating window is the second,
    /// and its tab at the edge is what turns it off: `isStreaming` is false the
    /// moment the window is docked, and false on a regular width, where there is no
    /// window at all.
    ///
    /// A call is the one exception to "looked at": it holds the stream through
    /// tab changes and backgrounding, because a call that dies when the phone
    /// locks is not a call (issue #78). The robot gates still apply — a robot
    /// put to sleep ends the call rather than the call keeping it awake.
    ///
    /// **`keepsSessionAlive`, never `hasActiveCall`.** The latter is only true
    /// once the system has handed the start back, so the permission ask and the
    /// callservicesd round trip before it were unguarded — and a suspend in that
    /// window destroys the `CameraSession` the call is being placed over, which
    /// is exactly where the first-ever tap lands while the microphone prompt is
    /// up.
    private var viewportIsOnScreen: Bool {
        guard viewportTarget != nil, session.isAwake else { return false }
        if call.keepsSessionAlive {
            return true
        }
        guard scenePhase == .active else { return false }
        return router.tab == .live || floating.isStreaming
    }

    private var keepsRemoteLinkAlive: Bool {
        RemoteLinkLifetime.shouldKeepAlive(isRemote: session.isRemote, phase: session.phase)
    }

    private func stopRemoteLink() {
        remoteLink?.stop()
        remoteLink = nil
    }

    /// A quick action lands on the Robot tab either way, because that is where the
    /// transition and any failure are shown.
    ///
    /// **It runs only against a connected robot, and waits for one.** On a cold
    /// launch the app opens on the gate, so the command stays in the inbox — it is
    /// peeked, not taken — until the session connects, which calls this again
    /// through `quickActionTrigger`. The inbox expires it (`QuickActionInbox`), so a robot
    /// connected much later never receives a command tapped for another moment.
    private func runQuickAction() {
        guard quickActions.peek() != nil else { return }
        router.tab = .robot
        guard isConnected, let action = quickActions.take() else { return }
        Task { await action.perform(on: session) }
    }

    private var isConnected: Bool {
        if case .connected = session.phase {
            true
        } else {
            false
        }
    }
}

/// Shared by the lifecycle, which decides when to stream, and the Live tab, which
/// decides what to draw. Both ask the same question and must not drift.
enum RootViewportTarget {
    @MainActor
    static func source(session: RobotSession, remoteLink: RemoteRobotLink?) -> ViewportModel.Source? {
        guard session.isBackendRunning else { return nil }
        switch session.link {
        case let .lan(address): return .lan(address)
        case .remote: return remoteLink.map { .remote($0.camera, connection: $0.client) }
        // The client itself is the source: it serves the geometry out of the app's
        // bundle and publishes the state stream, so there is no address to carry
        // and nothing else to look it up from.
        case .simulated: return session.capability(SimulatedRobotClient.self).map { .simulated($0) }
        case .none: return nil
        }
    }
}
