import Foundation
import ReachyJSON
@testable import ReachyKit
import Testing

@Suite("RelayRobotStore")
struct RelayRobotStoreTests {
    /// Its own suite name per test: `swift test --parallel` runs suites concurrently and
    /// `UserDefaults.standard` is one table shared by all of them.
    private func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "RelayRobotStoreTests.\(UUID().uuidString)"))
    }

    /// Decoded rather than built: `CentralRobot` has no memberwise initialiser on
    /// purpose, and this is the shape central sends.
    private func robots(_ json: String) throws -> [CentralRobot] {
        try JSONCodec.daemon.decode([CentralRobot].self, from: Data(json.utf8))
    }

    @Test("a listed robot comes back from a new store on the same defaults")
    func roundTrips() throws {
        let defaults = try makeDefaults()
        let listed = try robots(#"""
        [{"peerId":"p1","robotName":"Kitchen","meta":{"name":"Kitchen","hardware_id":"a1b2c3d4e5f60718"}}]
        """#)

        RelayRobotStore(defaults: defaults).remember(listed, for: "alice", at: Date(timeIntervalSince1970: 100))
        let records = RelayRobotStore(defaults: defaults).records(for: "alice")

        let seen = Date(timeIntervalSince1970: 100)
        #expect(records == [RelayRobotRecord(hardwareID: "a1b2c3d4e5f60718", name: "Kitchen", lastSeen: seen)])
        #expect(records.first?.schema == RelayRobotStore.schema)
    }

    /// Rule 4: identity is the hardware id. A robot without one cannot be told apart
    /// from the next listing, so it must not leave a row behind.
    @Test("a robot with no hardware id is not remembered")
    func refusesARobotWithoutHardwareID() throws {
        let store = try RelayRobotStore(defaults: makeDefaults())
        let listed = try robots(#"""
        [{"peerId":"p1","robotName":"Simulator"},
         {"peerId":"p2","robotName":"Blank","meta":{"name":"Blank","hardware_id":""}}]
        """#)

        let records = store.remember(listed, for: "alice")

        #expect(records.isEmpty)
        #expect(store.records(for: "alice").isEmpty)
        #expect(listed.compactMap { RelayRobotRecord(listing: $0, at: Date()) }.isEmpty)
    }

    @Test("forgetting removes one robot and leaves the others")
    func forgets() throws {
        let store = try RelayRobotStore(defaults: makeDefaults())
        let listed = try robots(#"""
        [{"peerId":"p1","meta":{"name":"Kitchen","hardware_id":"aaa"}},
         {"peerId":"p2","meta":{"name":"Workshop","hardware_id":"bbb"}}]
        """#)
        store.remember(listed, for: "alice")

        store.forget("aaa", for: "alice")

        #expect(store.records(for: "alice").map(\.hardwareID) == ["bbb"])
    }

    /// The relay is per account. A second account signing in on the same device must
    /// not see the first account's robots, and forgetting under one must not reach the
    /// other.
    @Test("each account keeps its own robots")
    func keepsAccountsApart() throws {
        let store = try RelayRobotStore(defaults: makeDefaults())
        try store.remember(robots(#"[{"peerId":"p1","meta":{"hardware_id":"aaa"}}]"#), for: "alice")
        try store.remember(robots(#"[{"peerId":"p2","meta":{"hardware_id":"bbb"}}]"#), for: "bob")

        store.forget("bbb", for: "alice")

        #expect(store.records(for: "alice").map(\.hardwareID) == ["aaa"])
        #expect(store.records(for: "bob").map(\.hardwareID) == ["bbb"])
    }

    @Test("a robot listed again updates its record in place and keeps a name it did not resend")
    func upserts() throws {
        let store = try RelayRobotStore(defaults: makeDefaults())
        try store.remember(
            robots(#"[{"peerId":"p1","robotName":"Kitchen","meta":{"hardware_id":"aaa"}}]"#),
            for: "alice",
            at: Date(timeIntervalSince1970: 100)
        )

        // A new peer id after a relay reconnect, and no name this time.
        let records = try store.remember(
            robots(#"[{"peerId":"p9","meta":{"hardware_id":"aaa"}}]"#),
            for: "alice",
            at: Date(timeIntervalSince1970: 500)
        )

        #expect(records == [
            RelayRobotRecord(hardwareID: "aaa", name: "Kitchen", lastSeen: Date(timeIntervalSince1970: 500)),
        ])
    }

    /// Central reports how long ago it last heard from the robot, and that moment is
    /// "seen", not the moment this device asked.
    @Test("last seen subtracts the age central reports")
    func subtractsTheReportedAge() throws {
        let listed = try robots(#"""
        [{"peerId":"p1","last_seen_age_seconds":40,"meta":{"hardware_id":"aaa"}}]
        """#)

        let record = try #require(RelayRobotRecord(listing: listed[0], at: Date(timeIntervalSince1970: 1000)))

        #expect(record.lastSeen == Date(timeIntervalSince1970: 960))
    }

    @Test("records come back most recently seen first")
    func ordersByRecency() throws {
        let store = try RelayRobotStore(defaults: makeDefaults())
        for (hardwareID, seconds) in [("aaa", 100.0), ("bbb", 300.0), ("ccc", 200.0)] {
            let listed = try robots(#"[{"peerId":"p","meta":{"hardware_id":"\#(hardwareID)"}}]"#)
            store.remember(listed, for: "alice", at: Date(timeIntervalSince1970: seconds))
        }

        #expect(store.records(for: "alice").map(\.hardwareID) == ["bbb", "ccc", "aaa"])
    }

    /// A record written with another schema means something this build does not know.
    /// It is dropped on read rather than shown with the wrong meaning.
    @Test("a record with another schema is not shown")
    func dropsAnotherSchema() throws {
        let defaults = try makeDefaults()
        let written = #"""
        {"alice":[{"schema":99,"hardwareID":"aaa","name":"Future","lastSeen":776000000},
                  {"schema":1,"hardwareID":"bbb","name":"Kitchen","lastSeen":776000000}]}
        """#
        defaults.set(Data(written.utf8), forKey: RelayRobotStore.key)

        let records = RelayRobotStore(defaults: defaults).records(for: "alice")

        #expect(records.map(\.hardwareID) == ["bbb"])
    }

    /// The old key keeps its shape: `KnownRobot.address` is not optional, and an older
    /// build decoding an address-less record there would read the whole list as empty.
    @Test("remembering writes its own key and leaves the known robots alone")
    func leavesKnownRobotsAlone() throws {
        let defaults = try makeDefaults()
        try RelayRobotStore(defaults: defaults).remember(
            robots(#"[{"peerId":"p1","meta":{"hardware_id":"aaa"}}]"#),
            for: "alice"
        )

        #expect(defaults.data(forKey: RelayRobotStore.key) != nil)
        #expect(defaults.object(forKey: KnownRobotStore.knownRobotsKey) == nil)
    }
}
