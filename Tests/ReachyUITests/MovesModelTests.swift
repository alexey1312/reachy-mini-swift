import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// Internal rather than private: `MovesCacheTests` needs the same robot.
final class MovesUIClient: RobotAPIClient, MovePlaybackClient, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var listCalls = 0
    private(set) var played: [(String, String)] = []
    private let beforePlay: @MainActor @Sendable (String) async -> Void
    private var movesByDataset: [String: [String]]
    private var failingDatasets: Set<String> = []
    /// Whether this transport carries an index route at all. False is the relay's
    /// case, and the one the session answers from its kept index.
    private var indexRoute = true
    private var playFailure: (any Error)?

    var offersMoveIndex: Bool {
        lock.withLock { indexRoute }
    }

    func setIndexRoute(_ offered: Bool) {
        lock.withLock { indexRoute = offered }
    }

    func setPlayFailure(_ error: (any Error)?) {
        lock.withLock { playFailure = error }
    }

    init(
        movesByDataset: [String: [String]] = [:],
        beforePlay: @escaping @MainActor @Sendable (String) async -> Void = { _ in }
    ) {
        self.beforePlay = beforePlay
        self.movesByDataset = movesByDataset
    }

    func setMoves(_ moves: [String], in dataset: String) {
        lock.withLock { movesByDataset[dataset] = moves }
    }

    struct ListFailure: Error {}

    func setDataset(_ dataset: String, failing: Bool) {
        lock.withLock {
            if failing {
                failingDatasets.insert(dataset)
            } else {
                failingDatasets.remove(dataset)
            }
        }
    }

    private var status: Components.Schemas.DaemonStatus {
        let json = """
        {"robot_name":"ui-test","state":"running","wireless_version":false,
         "desktop_app_daemon":false,"simulation_enabled":true,"mockup_sim_enabled":false,
         "backend_status":{"motor_control_mode":"enabled","error":null}}
        """
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Components.Schemas.DaemonStatus.self, from: Data(json.utf8))
    }

    func handshake() async throws -> RobotConnection.Handshake {
        .init(identity: .init(name: "ui-test", daemonVersion: "1.9.0"), status: status)
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        status
    }

    func wakeUp() async throws -> String {
        "wake"
    }

    func gotoSleep() async throws -> String {
        "sleep"
    }

    func listMoves(dataset: String) async throws -> [String] {
        try lock.withLock {
            listCalls += 1
            if failingDatasets.contains(dataset) {
                throw ListFailure()
            }
            return movesByDataset[dataset] ?? ["happy_move"]
        }
    }

    func playMove(dataset: String, move: String) async throws -> String {
        await beforePlay(move)
        return try lock.withLock {
            if let playFailure {
                throw playFailure
            }
            played.append((dataset, move))
            return "ui-move"
        }
    }

    /// Running once something was played, and not before: a play first stops
    /// whatever the daemon lists, and this double cannot stop anything.
    func runningMoveUUIDs() async throws -> Set<String> {
        lock.withLock { played.isEmpty ? [] : ["ui-move"] }
    }
}

@MainActor
@Suite("MovesModel")
struct MovesModelTests {
    @Test("an unseen library starts in the content-loading state")
    func initialContentLoading() {
        let model = MovesModel()

        #expect(model.isContentLoading)
        #expect(!model.loading)
    }

    @Test("load renders moves and refresh bypasses the session cache")
    func loadAndRefresh() async {
        let client = MovesUIClient()
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()

        await model.load(session: session)
        #expect(model.moves == ["happy_move"])
        #expect(!model.loading)
        await model.load(session: session)
        #expect(client.listCalls == 1)
        await model.load(session: session, refresh: true)
        #expect(client.listCalls == 2)
        session.disconnect()
    }

    /// The frame SwiftUI draws between the tab tap and `.task(id:)` running: `selection`
    /// has already moved, the load has not started yet, and whatever `moves` holds is on
    /// screen. Holding the previous library's list there is what reads as the jump.
    @Test("switching library never leaves the previous library's moves on screen")
    func switchingLibraryDropsStaleMoves() async {
        let client = MovesUIClient(movesByDataset: [
            MovesModel.libraries[0].dataset: ["dance_one"],
            MovesModel.libraries[1].dataset: ["joy"],
        ])
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()

        await model.load(session: session)
        #expect(model.moves == ["dance_one"])

        model.selection = 1
        #expect(model.moves.isEmpty)
        #expect(model.isContentLoading)

        await model.load(session: session)
        #expect(model.moves == ["joy"])
        #expect(!model.isContentLoading)
        session.disconnect()
    }

    /// Returning to a library already fetched this session must not re-enter the loading
    /// state: the list is known, so the rows belong on the very first frame.
    @Test("returning to a loaded library renders its moves without a load")
    func returningToLoadedLibraryIsInstant() async {
        let client = MovesUIClient(movesByDataset: [
            MovesModel.libraries[0].dataset: ["dance_one"],
            MovesModel.libraries[1].dataset: ["joy"],
        ])
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()

        await model.load(session: session)
        model.selection = 1
        await model.load(session: session)

        model.selection = 0
        #expect(model.moves == ["dance_one"])
        #expect(!model.loading)
        session.disconnect()
    }

    /// A failed fetch must not look like an answer: caching it would short-circuit every
    /// later `load` and leave "No moves" on screen until someone found the Refresh button.
    @Test("a failed load is retried on the next visit to the tab")
    func failedLoadRetriesOnRevisit() async {
        let client = MovesUIClient(movesByDataset: [MovesModel.libraries[0].dataset: ["dance_one"]])
        client.setDataset(MovesModel.libraries[0].dataset, failing: true)
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()

        await model.load(session: session)
        #expect(model.moves.isEmpty)
        #expect(!model.isContentLoading)
        #expect(!model.loading)
        #expect(client.listCalls == 1)

        client.setDataset(MovesModel.libraries[0].dataset, failing: false)
        await model.load(session: session)
        #expect(model.moves == ["dance_one"])
        #expect(client.listCalls == 2)
        session.disconnect()
    }

    /// The opposite half of the same policy: one bad round trip must not take away rows the
    /// robot already answered with.
    @Test("a failed refresh leaves the moves already on screen alone")
    func failedRefreshKeepsMoves() async {
        let client = MovesUIClient(movesByDataset: [MovesModel.libraries[0].dataset: ["dance_one"]])
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()

        await model.load(session: session)
        #expect(model.moves == ["dance_one"])

        client.setDataset(MovesModel.libraries[0].dataset, failing: true)
        await model.load(session: session, refresh: true)

        #expect(model.moves == ["dance_one"])
        #expect(!model.isContentLoading)
        #expect(!model.loading)
        session.disconnect()
    }

    /// A library the daemon answers as genuinely empty is a real answer, so it is cached and
    /// not re-fetched — the distinction a failure-caching policy would erase.
    @Test("an empty library is cached rather than re-fetched")
    func emptyLibraryIsCached() async {
        let client = MovesUIClient(movesByDataset: [MovesModel.libraries[0].dataset: []])
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()

        await model.load(session: session)
        #expect(model.moves.isEmpty)
        #expect(model.isLibraryEmpty)
        await model.load(session: session)

        #expect(client.listCalls == 1)
        session.disconnect()
    }

    @Test("refreshing loaded moves does not replace them with the content loader")
    func loadedRefreshIsNonBlocking() {
        let model = MovesModel.preview(moves: ["dance_one"], loading: true)

        #expect(model.loading)
        #expect(model.moves == ["dance_one"])
        #expect(!model.isContentLoading)
    }

    /// The daemon snaps the head across each burst of frames that share one
    /// timestamp, and these two recordings carry hundreds of them.
    @Test("the Music library leaves out the recordings that snap the head")
    func withholdsTheBrokenRecordings() {
        let model = MovesModel.preview(
            moves: [
                "michael-jackson-thriller-official-video-shortene",
                "michael-jackson-thriller",
                "queen-we-will-rock-you-official",
                "queen-we-will-rock-you",
            ],
            selection: 2
        )

        #expect(model.selectedLibrary.dataset == "Anne-Charlotte/music")
        #expect(model.moves == ["michael-jackson-thriller", "queen-we-will-rock-you"])
    }

    @Test("play forwards the selected library and restores button state")
    func play() async {
        let client = MovesUIClient()
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()
        model.selection = 1

        await model.play("joy", session: session)

        #expect(model.rowsAreEnabled(session))
        #expect(client.played.first?.0 == "pollen-robotics/reachy-mini-emotions-library")
        #expect(client.played.first?.1 == "joy")
        session.disconnect()
    }

    /// The reason used to live on the session, which is how a move failure and an
    /// Apps failure ended up in the same slot. It is the model's now.
    @Test("a refused move leaves its reason on the model, not the session")
    func playFailureIsOwnedHere() async {
        let client = MovesUIClient()
        client.setPlayFailure(ReachyKitError.daemonRejected(statusCode: 503))
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()

        await model.play("joy", session: session)

        #expect(model.lastError == ReachyKitError.daemonRejected(statusCode: 503).errorDescription)
        #expect(session.robotError == nil)
        session.disconnect()
    }

    /// Leaving the tab cancels the request underneath. `URLSession` calls that
    /// "cancelled", and printing that word at the reader is the bug this whole
    /// split came from.
    @Test("a cancelled move says nothing and leaves the standing reason alone")
    func cancelledPlayIsSilent() async {
        let client = MovesUIClient()
        client.setPlayFailure(ReachyKitError.daemonRejected(statusCode: 503))
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()
        await model.play("joy", session: session)
        let standing = model.lastError

        client.setPlayFailure(URLError(.cancelled))
        await model.play("joy", session: session)

        #expect(model.lastError == standing)
        session.disconnect()
    }

    @Test("a failed library load leaves its reason on the model")
    func loadFailureIsOwnedHere() async {
        let client = MovesUIClient()
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()
        client.setDataset(model.selectedLibrary.dataset, failing: true)

        await model.load(session: session)

        #expect(model.lastError?.isEmpty == false)
        #expect(session.robotError == nil)
        #expect(!model.isLibraryEmpty, "nobody said that the library is empty")
        session.disconnect()
    }

    @Test("a successful load clears the reason a previous one left")
    func successfulLoadClearsTheReason() async {
        let client = MovesUIClient()
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()
        client.setDataset(model.selectedLibrary.dataset, failing: true)
        await model.load(session: session)
        #expect(model.lastError != nil)

        client.setDataset(model.selectedLibrary.dataset, failing: false)
        await model.load(session: session, refresh: true)

        #expect(model.lastError == nil)
        session.disconnect()
    }

    /// Every phase in which a play would run beside another move has to refuse
    /// the tap: the daemon does not refuse a second play, it runs both, and the
    /// two write the head target in turn.
    @Test("the library is tappable only when nothing else holds the robot")
    func rowAvailabilityByPhase() {
        let model = MovesModel.preview()
        let playing = RobotSession.MoveActivity.playing(.preview(move: "wave"))

        #expect(model.rowsAreEnabled(.preview()))
        // Playing stays tappable: picking another move is how you change dance.
        #expect(model.rowsAreEnabled(.preview(moveActivity: playing)))
        #expect(!model.rowsAreEnabled(.preview(moveActivity: .stopping(.preview(move: "wave")))))
        #expect(!model.rowsAreEnabled(.preview(moveActivity: .recentring(uuid: "goto"))))
        // Parking asked for, its `goto` not yet answered.
        #expect(!model.rowsAreEnabled(.preview(moveActivity: .recentring(uuid: nil))))
        #expect(!model.rowsAreEnabled(.preview(status: .preview(motorMode: .disabled))))
        // The poll reads the robot awake once the motors are on, mid-animation.
        #expect(!model.rowsAreEnabled(.preview(powerTransition: .wakingUp)))
        #expect(!model.rowsAreEnabled(.preview(powerTransition: .goingToSleep)))
    }

    /// `stopMove` answers with a list rather than throwing, because both daemon
    /// tasks are stopped in parallel and both are seen through. Joining it is the
    /// model's job now.
    @Test("stop joins what refused into the model's own reason")
    func stopJoinsFailures() async {
        let client = MovesUIClient()
        let session = RobotSession { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        let model = MovesModel()
        await model.play("joy", session: session)

        await model.stop(session: session)

        let reason = model.lastError
        #expect(reason?.contains("Move:") == true)
        #expect(reason?.contains("Sound:") == true)
        #expect(session.robotError == nil)
        session.disconnect()
    }
}
