import Foundation
import ReachyKit

/// Open lists share one entry for each avatar on this device.
@MainActor
@Observable
final class PersonaListAvatars {
    @Observable
    final class Entry {
        var png: Data?
    }

    static let shared = PersonaListAvatars(store: .default)

    private let store: PersonaAvatarStore?
    private var entries: [String: [String: Entry]] = [:]

    init(store: PersonaAvatarStore? = nil) {
        self.store = store
    }

    func image(robot: String, name: String) -> Data? {
        entries[robot]?[name]?.png
    }

    func entry(robot: String, name: String) -> Entry {
        if let existing = entries[robot]?[name] {
            return existing
        }
        let entry = Entry()
        entries[robot, default: [:]][name] = entry
        return entry
    }

    func load(robot: String, names: [String]) async {
        guard let store else { return }
        let missing = names.filter { image(robot: robot, name: $0) == nil }
        let targets = missing.map { entry(robot: robot, name: $0) }
        let stored = await store.avatars(robot: robot, personas: missing)
        for (name, target) in zip(missing, targets) where target.png == nil {
            target.png = stored[name]
        }
    }

    /// Bind the draw to the saved personality. Deletion invalidates this entry.
    func destination(name: String, robot: String?) -> PersonaGenerationModel.Keep {
        guard let robot else { return { _ in } }
        let target = entry(robot: robot, name: name)
        return { png in
            guard self.entries[robot]?[name] === target else { return }
            target.png = png
            await self.store?.keep(png, robot: robot, persona: name)
        }
    }

    func remove(robot: String, name: String) async {
        entries[robot]?[name] = nil
        await store?.remove(robot: robot, persona: name)
    }
}
