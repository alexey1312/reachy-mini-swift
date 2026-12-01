import Foundation
import ReachyJSON

/// The one personality a person started to write and did not save.
///
/// Only a new personality is kept. A change to one the robot has is lost when the
/// editor closes unsaved, because the robot still holds the saved text.
/// One record, not one per robot: a draft belongs to the person writing it, and it
/// can be saved to whichever robot is connected next.
/// `CloudSettingsMirror` carries a fixed list of keys, and this key is not in it,
/// so the draft stays on this device.
public struct PersonaDraftStore {
    static let key = "ReachyKit.personaDraft"

    private let defaults: UserDefaults

    /// Injectable for the reason ``PinnedAppStore`` gives: `swift test --parallel`
    /// runs suites against one `UserDefaults` table.
    public init(defaults: UserDefaults = KnownRobots.defaults) {
        self.defaults = defaults
    }

    public func draft() -> ConversationPersonaDraft? {
        guard let data = defaults.data(forKey: Self.key),
              let record = try? JSONCodec.stored.decode(Record.self, from: data),
              record.schema == Record.schema
        else { return nil }
        return ConversationPersonaDraft(
            name: record.name,
            instructions: record.instructions,
            greeting: record.greeting,
            voice: record.voice
        )
    }

    /// Keeps the draft, or removes the record when there is nothing in it worth keeping.
    public func keep(_ draft: ConversationPersonaDraft) {
        let isEmpty = draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && draft.voice == nil
            && !draft.hasInstructions
            && draft.greeting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !isEmpty else {
            clear()
            return
        }
        let record = Record(
            schema: Record.schema,
            name: draft.name,
            instructions: draft.instructions,
            greeting: draft.greeting,
            voice: draft.voice
        )
        guard let data = try? JSONCodec.stored.encode(record) else { return }
        defaults.set(data, forKey: Self.key)
    }

    public func clear() {
        defaults.removeObject(forKey: Self.key)
    }

    /// The shape on disk. A record of another schema reads as no draft.
    struct Record: Codable, Equatable {
        static let schema = 1

        let schema: Int
        let name: String
        let instructions: String
        let greeting: String
        let voice: String?
    }
}
