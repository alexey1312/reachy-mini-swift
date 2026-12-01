import Foundation
import ReachyJSON

/// A robot that central listed for a Hugging Face account, remembered after central
/// stops listing it.
///
/// Central lists only what is online: it sweeps a peer whose lease lapsed. So a robot
/// that is off has no row at all unless this device remembers it, and this record is
/// that memory. The list then shows the robot as offline, with the date central last
/// listed it.
///
/// Keyed by hardware id and by nothing else (rule 4). A listing without one cannot be
/// told apart from the next listing, so it is not remembered — `init(listing:at:)`
/// answers `nil` for it.
public struct RelayRobotRecord: Codable, Hashable, Sendable, Identifiable {
    /// The `RelayRobotStore.schema` this record was written with. A record with
    /// another schema is dropped on read rather than shown.
    public let schema: Int
    public let hardwareID: String
    /// The name the robot last sent. `nil` when it never sent one.
    public var name: String?
    /// When central last listed the robot.
    public var lastSeen: Date

    public var id: String {
        hardwareID
    }

    public init(schema: Int = RelayRobotStore.schema, hardwareID: String, name: String?, lastSeen: Date) {
        self.schema = schema
        self.hardwareID = hardwareID
        self.name = name
        self.lastSeen = lastSeen
    }

    /// The record for a robot central lists now. `nil` when the robot sent no hardware id.
    ///
    /// `lastSeen` subtracts the age central reports, so it is the moment central last
    /// heard from the robot, not the moment this device asked.
    public init?(listing robot: CentralRobot, at date: Date) {
        guard let hardwareID = robot.hardwareID, !hardwareID.isEmpty else { return nil }
        let age = robot.lastSeenAgeSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
        self.init(
            hardwareID: hardwareID,
            name: robot.robotName ?? robot.meta?.name,
            lastSeen: date.addingTimeInterval(-age)
        )
    }
}

/// The robots each Hugging Face account has had listed on central, on this device.
///
/// One `UserDefaults` key holds every account, as a JSON object from account name to
/// records. Per account because the relay is per account: a robot of one account must
/// never appear under another account that signs in on the same device.
///
/// Not mirrored to iCloud, unlike `KnownRobotStore.knownRobotsKey`. `lastSeen` changes on
/// every listing, so a mirror would write to iCloud on every refresh. The value also
/// names the Hugging Face account, which the mirrored list does not carry. Another
/// device fills its own copy the first time it lists the account's robots.
///
/// The injectable defaults exist for the tests: `--parallel` runs suites concurrently
/// against one table.
public struct RelayRobotStore {
    public static let key = "ReachyKit.relayRobots"
    /// Bumped when the meaning of a field changes. An unknown key is something decoding
    /// already survives (rule 3).
    public static let schema = 1

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = KnownRobots.defaults) {
        self.defaults = defaults
    }

    /// The account's records, most recently seen first.
    public func records(for account: String) -> [RelayRobotRecord] {
        (book[account] ?? []).sorted { $0.lastSeen > $1.lastSeen }
    }

    /// Records every listed robot that carries a hardware id, and returns the account's
    /// records, most recently seen first.
    ///
    /// An upsert by hardware id. A robot that sent no name this time keeps the name it
    /// sent before.
    @discardableResult
    public func remember(_ robots: [CentralRobot], for account: String, at date: Date = Date()) -> [RelayRobotRecord] {
        var book = book
        var records = book[account] ?? []
        for robot in robots {
            guard var record = RelayRobotRecord(listing: robot, at: date) else { continue }
            if let index = records.firstIndex(where: { $0.hardwareID == record.hardwareID }) {
                record.name = record.name ?? records[index].name
                records[index] = record
            } else {
                records.append(record)
            }
        }
        book[account] = records
        write(book)
        return records.sorted { $0.lastSeen > $1.lastSeen }
    }

    public func forget(_ hardwareID: String, for account: String) {
        var book = book
        let records = (book[account] ?? []).filter { $0.hardwareID != hardwareID }
        book[account] = records.isEmpty ? nil : records
        write(book)
    }

    /// Every account's records with the current schema. A value that does not decode
    /// reads as empty, as every store here does, and the next write replaces it.
    private var book: [String: [RelayRobotRecord]] {
        guard let data = defaults.data(forKey: Self.key),
              let book = try? JSONCodec.stored.decode([String: [RelayRobotRecord]].self, from: data)
        else { return [:] }
        return book
            .mapValues { $0.filter { $0.schema == Self.schema } }
            .filter { !$0.value.isEmpty }
    }

    private func write(_ book: [String: [RelayRobotRecord]]) {
        guard !book.isEmpty else {
            defaults.removeObject(forKey: Self.key)
            return
        }
        guard let data = try? JSONCodec.stored.encode(book) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
