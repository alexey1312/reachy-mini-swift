import Foundation
import ReachyJSON
import ReachyKit
@testable import ReachyUI
import Testing

/// Answers each call with the next scripted result, and repeats the last one.
private final class ScriptedListing: CentralRobotListing, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Result<[CentralRobot], any Error>]

    init(_ answers: [Result<[CentralRobot], any Error>]) {
        self.answers = answers
    }

    func robots() async throws -> [CentralRobot] {
        try next().get()
    }

    /// Synchronous, because `NSLock` is unavailable from an asynchronous context.
    private func next() -> Result<[CentralRobot], any Error> {
        lock.lock()
        defer { lock.unlock() }
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }
}

/// The account and the clock, as values a test can change after the model has
/// taken the closures that read them.
@MainActor
private final class Surroundings {
    var account: String? = "alice"
    var now = Date(timeIntervalSince1970: 1000)
}

/// What the list shows once this device remembers the robots central listed.
@MainActor
@Suite("Your Reachies — remembered robots", .timeLimit(.minutes(1)))
struct YourReachiesMemoryTests {
    private static let kitchen = #"{"peerId":"p1","robotName":"Kitchen","meta":{"hardware_id":"aaa"}}"#
    private static let workshop = #"{"peerId":"p2","robotName":"Workshop","meta":{"hardware_id":"bbb"}}"#

    private static func robots(_ entries: String...) throws -> [CentralRobot] {
        try JSONCodec.daemon.decode([CentralRobot].self, from: Data("[\(entries.joined(separator: ","))]".utf8))
    }

    /// Its own suite name per test: `--parallel` runs suites concurrently against
    /// one `UserDefaults.standard`.
    private func makeStore() throws -> RelayRobotStore {
        let suite = "YourReachiesMemoryTests.\(UUID().uuidString)"
        return try RelayRobotStore(defaults: #require(UserDefaults(suiteName: suite)))
    }

    private func offline(_ model: YourReachiesModel) -> [RelayRobotRecord] {
        if case let .listed(_, offline) = model.state {
            offline
        } else {
            []
        }
    }

    private func model(
        _ answers: [Result<[CentralRobot], any Error>],
        store: RelayRobotStore,
        surroundings: Surroundings
    ) -> YourReachiesModel {
        YourReachiesModel(
            listing: ScriptedListing(answers),
            isSignedIn: { true },
            account: { surroundings.account },
            memory: store,
            now: { surroundings.now }
        )
    }

    @Test("a robot central stops listing stays on screen as offline, beside the online ones")
    func mergesOnlineAndOffline() async throws {
        let both = try Self.robots(Self.kitchen, Self.workshop)
        let kitchenOnly = try Self.robots(Self.kitchen)
        let surroundings = Surroundings()
        let model = try model(
            [.success(both), .success(kitchenOnly)],
            store: makeStore(),
            surroundings: surroundings
        )

        await model.load()
        surroundings.now = Date(timeIntervalSince1970: 2000)
        await model.refresh()

        #expect(model.state == .listed(kitchenOnly, offline: [
            RelayRobotRecord(hardwareID: "bbb", name: "Workshop", lastSeen: Date(timeIntervalSince1970: 1000)),
        ]))
    }

    /// Every robot off is not "none online" any more: the list still has rows,
    /// so a failed refresh over it annotates rather than replaces.
    @Test("with every robot off the remembered ones are listed, not the empty state")
    func listsEveryRobotOffline() async throws {
        let surroundings = Surroundings()
        let model = try model(
            [.success(Self.robots(Self.kitchen)), .success([])],
            store: makeStore(),
            surroundings: surroundings
        )

        await model.load()
        await model.refresh()

        guard case let .listed(online, offline) = model.state else {
            Issue.record("expected a list, got \(model.state)")
            return
        }
        #expect(online.isEmpty)
        #expect(offline.map(\.hardwareID) == ["aaa"])
        #expect(model.state.hasRobots)
    }

    @Test("nothing online and nothing remembered is the empty state")
    func emptyWithNothingRemembered() async throws {
        let model = try model([.success([])], store: makeStore(), surroundings: Surroundings())

        await model.load()

        #expect(model.state == .empty)
    }

    @Test("forgetting an offline robot removes its row and its record")
    func forgets() async throws {
        let store = try makeStore()
        let surroundings = Surroundings()
        let model = try model(
            [.success(Self.robots(Self.kitchen, Self.workshop)), .success([])],
            store: store,
            surroundings: surroundings
        )
        await model.load()
        await model.refresh()
        let kitchen = try #require(offline(model).first { $0.hardwareID == "aaa" })

        model.forget(kitchen)

        #expect(store.records(for: "alice").map(\.hardwareID) == ["bbb"])
        #expect(offline(model).map(\.hardwareID) == ["bbb"])

        let workshop = try #require(offline(model).first)
        model.forget(workshop)

        #expect(model.state == .empty)
        #expect(store.records(for: "alice").isEmpty)
    }

    /// The empty state says that central answered. After a failed refresh it did not,
    /// so the screen showed the error over "None … are online".
    @Test("forgetting the last row after a failed refresh shows the failure")
    func forgetsLastRowAfterFailure() async throws {
        let model = try model(
            [.success(Self.robots(Self.kitchen)), .success([]), .failure(CentralRelayClient.Failure.http(503))],
            store: makeStore(),
            surroundings: Surroundings()
        )
        await model.load()
        await model.refresh()
        await model.refresh()
        let reason = try #require(model.lastRefreshError)
        let record = try #require(offline(model).first)

        model.forget(record)

        #expect(model.state == .failed(reason))
        #expect(model.lastRefreshError == nil)
    }

    /// A forgotten robot is not banned: the next listing that carries it remembers it
    /// again, because it is online and this account's.
    @Test("a forgotten robot comes back when central lists it again")
    func returnsWhenListedAgain() async throws {
        let store = try makeStore()
        let kitchen = try Self.robots(Self.kitchen)
        let model = model(
            [.success(kitchen), .success([]), .success(kitchen)],
            store: store,
            surroundings: Surroundings()
        )
        await model.load()
        await model.refresh()
        let record = try #require(store.records(for: "alice").first)
        model.forget(record)

        await model.refresh()

        #expect(model.state == .listed(kitchen))
        #expect(store.records(for: "alice").map(\.hardwareID) == ["aaa"])
    }

    @Test("every listing moves the robot's last-seen date")
    func updatesLastSeen() async throws {
        let store = try makeStore()
        let surroundings = Surroundings()
        let kitchen = try Self.robots(Self.kitchen)
        let model = model(
            [.success(kitchen), .success(kitchen), .success([])],
            store: store,
            surroundings: surroundings
        )

        await model.load()
        surroundings.now = Date(timeIntervalSince1970: 5000)
        await model.refresh()
        surroundings.now = Date(timeIntervalSince1970: 9000)
        await model.refresh()

        #expect(store.records(for: "alice").map(\.lastSeen) == [Date(timeIntervalSince1970: 5000)])
        #expect(model.state == .listed([], offline: [
            RelayRobotRecord(hardwareID: "aaa", name: "Kitchen", lastSeen: Date(timeIntervalSince1970: 5000)),
        ]))
    }

    /// Records are per account. A model that cannot name the account must not file
    /// robots under a blank one, where the next account would find them.
    @Test("without an account name nothing is remembered")
    func remembersNothingWithoutAnAccount() async throws {
        let store = try makeStore()
        let surroundings = Surroundings()
        surroundings.account = ""
        let model = try model(
            [.success(Self.robots(Self.kitchen)), .success([])],
            store: store,
            surroundings: surroundings
        )

        await model.load()
        await model.refresh()

        #expect(model.state == .empty)
        #expect(store.records(for: "").isEmpty)
    }

    @Test("another account sees only its own remembered robots")
    func keepsAccountsApart() async throws {
        let store = try makeStore()
        let surroundings = Surroundings()
        let model = try model(
            [.success(Self.robots(Self.kitchen)), .success([])],
            store: store,
            surroundings: surroundings
        )
        await model.load()

        surroundings.account = "bob"
        model.accountChanged()
        await model.load()

        #expect(model.state == .empty)
        #expect(store.records(for: "alice").map(\.hardwareID) == ["aaa"])
    }

    /// A failed request says nothing about which robots are on, so it may not turn
    /// remembered robots into "offline" rows over nothing.
    @Test("a failed first request shows the failure, not the remembered robots")
    func failureShowsNoOfflineRows() async throws {
        let store = try makeStore()
        try store.remember(Self.robots(Self.kitchen), for: "alice")
        let model = model(
            [.failure(CentralRelayClient.Failure.http(503))],
            store: store,
            surroundings: Surroundings()
        )

        await model.load()

        guard case .failed = model.state else {
            Issue.record("expected a failure, got \(model.state)")
            return
        }
    }

    @Test("an offline row says when central last listed the robot")
    func captionsTheLastSighting() throws {
        let surroundings = Surroundings()
        let model = try model([.success([])], store: makeStore(), surroundings: surroundings)
        let threeDaysAgo = surroundings.now.addingTimeInterval(-3 * 86400)
        let record = RelayRobotRecord(hardwareID: "aaa", name: "Kitchen", lastSeen: threeDaysAgo)

        #expect(model.offlineCaption(for: record).hasPrefix("Offline · seen "))
    }
}
