import Foundation
import Network
import Observation
import OpenAPIRuntime

/// Connection lifecycle for one robot: handshake, health polling, wake/sleep and recorded moves.
@MainActor
@Observable
public final class RobotSession {
    public enum ConnectionPhase: Equatable, Sendable {
        case idle
        case connecting(ConnectionStep)
        case connected(RobotIdentity)
        case unreachable(RobotIdentity)
        /// Another client of central holds the robot, and this session gave it up for
        /// that client (`RobotSession+Lending`).
        case lent(RobotIdentity)
    }

    /// How the robot is being reached, named rather than inferred.
    ///
    /// `address == nil` used to carry this meaning implicitly in four places, and
    /// it was read as "not connected" in three of them — which is what hid the
    /// camera, the log console and the joystick from a perfectly live relay
    /// session. A remote session has no address to dial: by the time its client
    /// arrives it is already talking to the robot.
    public enum Link: Equatable, Sendable {
        case none
        case lan(RobotAddress)
        case remote
        /// No robot at all: a simulator running inside this process.
        ///
        /// **Not `.remote`, and the difference is not cosmetic.** `isRemote` is
        /// `link == .remote`, `hasCamera` reads `isRemote` first and `flavour`
        /// answers `.remote` before it looks at the status at all — so a simulator
        /// arriving through `connect(using:)` would be handed a camera tab over
        /// nothing and captioned "Hugging Face relay". Nor `.lan`: there is no
        /// address, which is what keeps it out of `KnownRobots` and out of the
        /// screens that dial one.
        case simulated
    }

    /// Where a connection attempt currently stands. Split out of `.connecting`
    /// so a failure names the step it happened on instead of collapsing into one
    /// opaque spinner.
    public enum ConnectionStep: Equatable, Sendable {
        case handshaking
        case checkingBackend(RobotIdentity)
        /// The daemon answered but is below the supported baseline. Terminal until
        /// the user updates the robot or backs out — ADR 0001 forbids sending it any
        /// command, and its own `/update/*` route is the way out.
        case needsDaemonUpdate(RobotIdentity, DaemonUpdateRequirement)
        /// The handshake succeeded but the robot backend is down. Terminal until
        /// the user picks one of start / proceed / cancel — starting it here would
        /// move the robot without being asked.
        case backendUnavailable(RobotIdentity, daemonMessage: String?)
        /// Latched for explicit connects only; automatic attempts fall back to
        /// `.idle` so the candidate loop keeps sweeping.
        case failed(ConnectionStage, message: String)
    }

    /// Wake and sleep are long enough — a cold backend start is budgeted at 90 s —
    /// that the UI has to show what the robot is doing meanwhile.
    ///
    /// `Codable` because the widget persists one across a process boundary
    /// (`RobotPowerTransitionState`): an intent runs in the extension and the next
    /// render is a different process, so what is in flight has to be written down
    /// rather than held. One vocabulary for both, so the two cannot drift.
    public enum PowerTransition: String, Codable, Equatable, Sendable {
        case startingBackend
        case stoppingBackend
        case wakingUp
        case goingToSleep
    }

    public struct MovePlayback: Equatable, Sendable {
        /// Which recorded move this is. Absent for playback the app did not start:
        /// `/api/move/running` answers with UUIDs and nothing else — no dataset, no
        /// name — so a move found already running after a relaunch can only be
        /// named when the UUID matches the one this app persisted.
        public struct Identity: Equatable, Sendable {
            public let dataset: String
            public let move: String

            public init(dataset: String, move: String) {
                self.dataset = dataset
                self.move = move
            }
        }

        public let uuid: String
        public let identity: Identity?

        public init(uuid: String, identity: Identity?) {
            self.uuid = uuid
            self.identity = identity
        }

        public var dataset: String? {
            identity?.dataset
        }

        public var move: String? {
            identity?.move
        }
    }

    /// What the robot is doing about moves, as one value.
    ///
    /// Three independent flags would allow combinations that do not exist —
    /// stopping and parking at once — and the screen would have to rule them out
    /// by hand. `currentMove` and `isStoppingMove` are derived from this rather
    /// than stored beside it, so they cannot disagree with it.
    public enum MoveActivity: Equatable, Sendable {
        case playing(MovePlayback)
        case stopping(MovePlayback)
        /// The daemon's own zero pose, a move task like any other — `nil` until the
        /// `goto` answers, because the phase is claimed before it is sent.
        case recentring(uuid: String?)

        /// `nil` while parking: returning to neutral is not playback. It has no
        /// dataset, no row to highlight in the library, and nothing to stop.
        public var playback: MovePlayback? {
            switch self {
            case let .playing(playback), let .stopping(playback): playback
            case .recentring: nil
            }
        }

        var uuid: String? {
            switch self {
            case let .playing(playback), let .stopping(playback): playback.uuid
            case let .recentring(uuid): uuid
            }
        }
    }

    // `internal(set)` rather than `private(set)`: the connect and power protocols
    // live in sibling files, and a `private` setter is scoped to this one. The preview
    // fixtures do the same, parking a session in a state no real connection would reach.
    public internal(set) var phase: ConnectionPhase = .idle
    public internal(set) var link: Link = .none
    public internal(set) var lastStatus: Components.Schemas.DaemonStatus?
    /// How long the last status poll took to answer, or nil while no answer is current.
    ///
    /// Not seeded from the handshake: that reads the same route through a different
    /// call, so its figure is not comparable with the ones that follow.
    public internal(set) var lastRoundTrip: Duration?
    /// The robot's own last failure: it could not be reached, or it would not
    /// change power state. Nothing else belongs here.
    ///
    /// It used to be `lastError` and every funnel in the session wrote to it,
    /// which is how an Apps failure — and, before that, a *cancelled* Apps call —
    /// ended up printed on the robot screen. A feature's failure is its screen's
    /// news and lives in that screen's model; connection and power have no screen
    /// of their own, because they are the state of the robot rather than of a
    /// feature. Write only through `report(_:)`, and only from
    /// `RobotSession+Power` and `RobotSession+Connect`.
    public internal(set) var robotError: String?
    /// What the handshake concluded about the daemon's version. Kept as the verdict
    /// rather than as a sentence: `ReachyKit` links no string catalogue, so the
    /// words are the screen's to choose (`DaemonCompatibilityCaption`).
    public internal(set) var compatibility: DaemonCompatibility?
    /// Answered by the handshake, not by the version string: `/api/daemon/robot-name`
    /// postdates 1.9.0, and the name field is greyed out rather than left to fail on save.
    public internal(set) var supportsRename = true
    /// Whether this connection offers the first run, and where finishing it writes (#169).
    var firstRun = FirstRunState()
    /// What outlives a connection: the LAN channel the UI opens, and this device's record.
    public var firstRunServices = FirstRunServices()
    /// Opens an encrypted way to the conversation app on the LAN; the UI supplies it.
    public var openEncryptedConversation: OpenEncryptedConversation?
    /// The robots this device has met, the last address, and the robot an automatic
    /// attempt is held to. A test replaces it with a store on a suite of its own, because
    /// `--parallel` connects other sessions against the shared one at the same time.
    var knownRobots = KnownRobots.store
    /// True from a `playMove` call until the daemon answered it (`RobotSession+Moves`).
    public internal(set) var isStartingMove = false
    public internal(set) var moveActivity: MoveActivity?
    /// The walk to a move's first frame while it is on screen, and the start it
    /// belongs to (`MoveLeadIn`).
    @ObservationIgnored var leadInUUID: String?
    @ObservationIgnored var moveStart: MoveStart?
    /// Who waits for the start or the Stop under way (`releaseMove`).
    @ObservationIgnored var moveWaiters: [CheckedContinuation<Void, Never>] = []

    /// The app holding the robot, as the daemon last reported it — raw, including
    /// the states the widget snapshot filters out. A dock has to be able to say
    /// "stopped with an error", which is exactly what `isBusy` discards.
    ///
    /// Written only by `recordRunning(_:)`, which every app command already passes
    /// through, so this and the cross-process snapshot can never disagree.
    public internal(set) var runningApp: RobotAppStatus?
    public internal(set) var powerTransition: PowerTransition?
    /// Explicit Disconnect suppresses discovery-driven reconnect until the user connects again.
    public internal(set) var automaticConnectionAllowed = true

    /// The address to dial, and nothing more. Every caller that reads this is
    /// asking for the HTTP transport — the daemon's own API, a WebSocket on port
    /// 8000, a job log — so a remote session correctly answers `nil` and the
    /// features behind it stay closed. What must *not* be inferred from `nil` is
    /// "no robot": ask `phase` for that, or `isRemote` for the reason.
    public var address: RobotAddress? {
        if case let .lan(address) = link {
            address
        } else {
            nil
        }
    }

    public var isRemote: Bool {
        link == .remote
    }

    let configuration: Configuration
    var client: (any RobotAPIClient)?
    package internal(set) var connectionAttemptID = UUID() {
        didSet { updateReturnWait?.cancel() }
    }

    /// Read through `isReconnectingAfterUpdate` (`RobotSession+Update`).
    var updateReconnectCount = 0
    /// The wait for a relayed robot to come back after its update. Lives in `RobotSession+Update`.
    var updateReturnWait: Task<Bool, Never>?

    /// Not `private`: `connect(to:)` lives in `RobotSession+Connect.swift`, like
    /// the rest of the connection protocol.
    let makeClient: @Sendable (RobotAddress) throws -> any RobotAPIClient
    /// Where the widget reads what this session last saw. The widget's process
    /// cannot connect to anything, so this is the only thing it has.
    let snapshots: RobotSnapshotStore
    /// The installed apps, for a widget that has to offer a menu of them without
    /// being able to ask. Written wherever this session lists them anyway, so it
    /// costs the robot nothing. Lives in `RobotSession+Apps`.
    let appsCache: RobotAppsCacheStore
    /// What this session last asked the robot to play, kept across launches so a
    /// move found still running can be named rather than merely noticed.
    let playbacks: MovePlaybackStore
    /// The app catalogue and the move index, on disk, so a cold start does not
    /// spend a Hugging Face round trip re-learning what it was already told.
    /// `nil` means this session does not persist them. Lives in
    /// `RobotSession+Cache`.
    let catalogues: RobotCatalogueCache?
    private var pollTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    /// Not `private`: recorded moves live in `RobotSession+Moves`, a sibling file.
    var movePollTask: Task<Void, Never>?
    var moveRestoreTask: Task<Void, Never>?
    var moveCache: [String: [String]] = [:]
    /// When the oldest library in `moveCache` was read off the robot, carried
    /// across every rewrite of the stored index. Lives in `RobotSession+Cache`.
    var moveIndexTakenAt: Date?
    /// Both lists cost the robot a Hugging Face round trip, so they are held for
    /// the life of the connection — and only that long. Not `private`: the store
    /// lives in `RobotSession+Apps`, a sibling file.
    var appCatalogueCache: [RobotApp]?
    var installedAppsCache: [RobotApp]?
    /// Whether this session woke the robot for the app now running, and whether a
    /// restart is in flight. Lives in `RobotSession+AppLifecycle`.
    var appLifecycle = AppLifecycleState()
    /// The teleop surfaces driving the robot now. Lives in `RobotSession+Teleop`.
    var teleopVisits = TeleopVisits()
    /// The daemon answers `hf-auth/status` by running `whoami` against the Hub, so
    /// this is held for the connection too. Lives in `RobotSession+HFAuth`.
    var hfAccountCache: HFAuthStatus?

    /// Production session talking to a real daemon.
    public convenience init(configuration: Configuration = .init()) {
        self.init(configuration: configuration, catalogues: .default) { try RobotConnection(address: $0) }
    }

    /// Injectable client factory for tests.
    ///
    /// `snapshots` and `appsCache` are injectable for the same reason the client
    /// is: they write into `UserDefaults`, and `--parallel` runs suites
    /// concurrently against one table.
    ///
    /// `catalogues` is the one that defaults to *nothing* rather than to a real
    /// store, because the file system is a table with no suites in it: a default
    /// of `.default` would have every suite reading and writing one `Caches`
    /// directory, and the production path names it explicitly instead.
    public init(
        configuration: Configuration = .init(),
        snapshots: RobotSnapshotStore = RobotSnapshotStore(),
        appsCache: RobotAppsCacheStore = RobotAppsCacheStore(),
        playbacks: MovePlaybackStore = MovePlaybackStore(),
        catalogues: RobotCatalogueCache? = nil,
        makeClient: @escaping @Sendable (RobotAddress) throws -> any RobotAPIClient
    ) {
        self.configuration = configuration
        self.snapshots = snapshots
        self.appsCache = appsCache
        self.playbacks = playbacks
        self.catalogues = catalogues
        self.makeClient = makeClient
    }

    func resetConnectionState() {
        pollTask?.cancel()
        pollTask = nil
        movePollTask?.cancel()
        movePollTask = nil
        moveRestoreTask?.cancel()
        moveRestoreTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        client = nil
        link = .none
        lastStatus = nil
        compatibility = nil
        supportsRename = true
        firstRun = FirstRunState()
        moveActivity = nil
        powerTransition = nil
        // A start on the last robot must not hold the controls of the next one.
        settleStart()
        // Assigned rather than passed through `recordRunning`, which is what keeps
        // a disconnect from reading as an app letting go: nothing is parked here.
        runningApp = nil
        // A wake performed for an app names *this* robot, and the next connection
        // may be a different one. Nothing is owed across that boundary.
        appLifecycle = AppLifecycleState()
        // The same for a parking: a visit that closed on the last robot must not
        // park the next one when its grace runs out.
        teleopVisits = TeleopVisits()
        moveCache = [:]
        moveIndexTakenAt = nil
        appCatalogueCache = nil
        installedAppsCache = nil
        hfAccountCache = nil
        phase = .idle
    }

    /// Network changes shouldn't wait for the next poll tick: losing the path
    /// drops to `.unreachable` immediately; regaining it restarts polling now.
    func startPathMonitor(identity: RobotIdentity) {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor in
                self?.pathChanged(satisfied: satisfied, identity: identity)
            }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func pathChanged(satisfied: Bool, identity: RobotIdentity) {
        guard client != nil else { return }
        if !satisfied {
            if case .connected = phase {
                phase = .unreachable(identity)
            }
        } else if case .unreachable = phase {
            startPolling(identity: identity)
        }
    }

    func startPolling(identity: RobotIdentity) {
        pollTask?.cancel()
        pollTask = Task { [configuration] in
            var consecutiveSuccesses = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: configuration.pollInterval)
                guard !Task.isCancelled, let client = self.client else { return }
                do {
                    let started = ContinuousClock.now
                    let status = try await client.daemonStatus()
                    lastRoundTrip = started.duration(to: .now)
                    lastStatus = status
                    // The widget's only source of truth, refreshed wherever the
                    // session already learns something — no extra round trip.
                    recordSnapshot(identity: identity)
                    if case .unreachable = phase {
                        consecutiveSuccesses += 1
                        if consecutiveSuccesses >= configuration.requiredConsecutiveSuccesses {
                            phase = .connected(identity)
                        }
                    } else {
                        consecutiveSuccesses = 1
                    }
                } catch {
                    // A cancelled poll learned nothing about the robot: the request
                    // aborted by `disconnect()` or a new attempt throws in here too,
                    // and writing `.unreachable` would overwrite the phase the
                    // canceller just set. Same hazard `isAttemptLive` guards on the
                    // connect path.
                    guard !Task.isCancelled else { return }
                    consecutiveSuccesses = 0
                    lastRoundTrip = nil
                    phase = .unreachable(identity)
                }
            }
        }
    }
}
