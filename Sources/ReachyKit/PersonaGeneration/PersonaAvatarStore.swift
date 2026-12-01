import CryptoKit
import Foundation
import os
import ReachyJSON

/// The avatars Pollen's Space drew, kept on this device beside the personalities
/// they belong to.
///
/// **The robot does not get them.** The conversation app has `personalities.avatar`,
/// and this app does not call it: an avatar is drawn for the person who asked, and
/// the robot's own picker shows none. So a personality has its avatar on the device
/// that generated it and a monogram everywhere else.
///
/// Keyed by the robot and the personality, because a personality is the robot's:
/// `user_personalities/chef` on one robot and on another are two personalities.
/// One file per avatar, written with `.atomic`, so completeness is free — the
/// argument ``RobotCatalogueCache`` makes. File names are digests, because a robot's
/// name is free text; the raw keys are inside the record and checked on the way out.
///
/// `Library/Application Support` of this process, not `Caches`: nothing can draw
/// the same avatar again, so the system may not reclaim it. Not the app group,
/// because no extension shows a personality. Not in the iCloud mirror, which carries
/// a fixed list of `UserDefaults` keys and no files.
public actor PersonaAvatarStore {
    /// Bumped when the meaning of a field changes. A record of another schema reads as no avatar.
    public static let schema = 1
    /// A 256 px PNG is tens of kilobytes; anything near this is not an avatar.
    static let maxRecordBytes = 1024 * 1024

    private nonisolated static let log = Logger(
        subsystem: "com.alexey1312.ReachyMini",
        category: "PersonaAvatarStore"
    )

    private let root: URL

    private nonisolated var fileManager: FileManager {
        .default
    }

    public init(root: URL) {
        self.root = root
    }

    public static var `default`: PersonaAvatarStore {
        PersonaAvatarStore(root: defaultRoot)
    }

    static var defaultRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return support.appendingPathComponent("ReachyMini/persona-avatars", isDirectory: true)
    }

    // MARK: - Layout

    nonisolated func directory(for robot: String) -> URL {
        root.appendingPathComponent(Self.digest(robot), isDirectory: true)
    }

    /// Internal so a test can put a file where the store looks.
    nonisolated func url(robot: String, persona: String) -> URL {
        directory(for: robot).appendingPathComponent("\(Self.digest(persona)).json", isDirectory: false)
    }

    private nonisolated static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Reading

    /// The PNG, or nil for anything that cannot be shown: absent, unreadable, of
    /// another schema, or written for another robot or personality.
    public func avatar(robot: String, persona: String) -> Data? {
        guard let data = try? Data(contentsOf: url(robot: robot, persona: persona)),
              let record = try? JSONCodec.stored.decode(Record.self, from: data),
              record.schema == Self.schema, record.robot == robot, record.persona == persona
        else { return nil }
        return record.png
    }

    /// The avatars of these personalities that this device has, by personality.
    public func avatars(robot: String, personas: [String]) -> [String: Data] {
        var found: [String: Data] = [:]
        for persona in personas {
            found[persona] = avatar(robot: robot, persona: persona)
        }
        return found
    }

    // MARK: - Writing

    /// Keeps the PNG for this personality, in place of any older one.
    public func keep(_ png: Data, robot: String, persona: String) {
        let record = Record(schema: Self.schema, robot: robot, persona: persona, png: png)
        guard let data = try? JSONCodec.stored.encode(record), data.count <= Self.maxRecordBytes else {
            Self.log.warning("An avatar record was too large to keep")
            return
        }
        let destination = url(robot: robot, persona: persona)
        do {
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: destination, options: .atomic)
        } catch {
            Self.log.warning("Could not keep an avatar: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func remove(robot: String, persona: String) {
        try? fileManager.removeItem(at: url(robot: robot, persona: persona))
    }

    /// Removes the avatars of personalities the robot no longer has, so a new
    /// personality under an old name does not come back with the old face.
    public func prune(robot: String, keeping personas: Set<String>) {
        let kept = Set(personas.map { url(robot: robot, persona: $0).lastPathComponent })
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory(for: robot),
            includingPropertiesForKeys: nil
        ) else { return }
        for entry in entries where !kept.contains(entry.lastPathComponent) {
            try? fileManager.removeItem(at: entry)
        }
    }

    /// The shape on disk. `png` is base64 under `JSONCodec.stored`, which is
    /// Foundation's default and frozen.
    struct Record: Codable, Equatable {
        let schema: Int
        let robot: String
        let persona: String
        let png: Data
    }
}
