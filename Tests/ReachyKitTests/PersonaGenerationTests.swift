import Foundation
@testable import ReachyKit
import Testing

/// What the Space's text becomes before the editor sees it, and what this device
/// keeps of the avatar.
@Suite("Persona generation")
struct PersonaGenerationTests {
    // MARK: - The name

    @Test("a name is repaired into one the app accepts", arguments: [
        ("Grumpy Chef", "grumpy_chef"),
        ("grumpy_chef", "grumpy_chef"),
        ("  Le Chef Étoilé!  ", "le_chef_etoile"),
        ("Шеф-повар", "sef_povar"),
        ("Captain 🏴‍☠️ Hook", "captain_hook"),
        ("a--b__c", "a_b_c"),
        ("🎉🎉", ""),
    ])
    func repairsNames(text: String, expected: String) {
        let repaired = ConversationPersonaDraft.repairedName(text)
        #expect(repaired == expected)
        if !repaired.isEmpty {
            #expect(ConversationPersonaDraft.isValidName(repaired))
        }
    }

    @Test("a repaired name is clamped and ends on a letter or a digit")
    func clampsNames() {
        let repaired = ConversationPersonaDraft.repairedName(String(repeating: "word ", count: 20))
        #expect(repaired.count <= GeneratedPersona.maxNameLength)
        #expect(repaired.last != "_")
    }

    @Test("a name another personality has takes the next free number")
    func uniqueNames() {
        let persona = GeneratedPersona(name: "Grumpy Chef", instructions: "Cook.")
        let draft = persona.draft(voices: [], taken: ["grumpy_chef", "grumpy_chef_2"], idea: "")
        #expect(draft.name == "grumpy_chef_3")
    }

    @Test("a name with nothing left falls back to the look, then the idea, then a word")
    func nameFallbacks() {
        let fromLook = GeneratedPersona(name: "🎉", instructions: "x", look: "pirate hat")
        #expect(fromLook.draft(voices: [], taken: [], idea: "").name == "pirate_hat")
        let fromIdea = GeneratedPersona(name: "", instructions: "x")
        #expect(fromIdea.draft(voices: [], taken: [], idea: "Sea captain").name == "sea_captain")
        let bare = GeneratedPersona(name: "", instructions: "x")
        #expect(bare.draft(voices: [], taken: [], idea: "🎉").name == "personality")
    }

    // MARK: - The voice

    @Test("a voice takes the robot's spelling, and one the robot lacks is the app's default")
    func mapsVoices() {
        #expect(GeneratedPersona.voice("CORAL", in: ["alloy", "coral"]) == "coral")
        #expect(GeneratedPersona.voice(" alloy ", in: ["alloy"]) == "alloy")
        #expect(GeneratedPersona.voice("Aiden", in: ["alloy", "coral"]) == nil)
        #expect(GeneratedPersona.voice("alloy", in: []) == nil)
        #expect(GeneratedPersona.voice(nil, in: ["alloy"]) == nil)
    }

    // MARK: - Reading the answer

    @Test("a field of the wrong type costs that field and not the personality")
    func lenientFields() throws {
        let persona = try #require(GeneratedPersona.parse(
            #"{"name": 7, "instructions": "Be brief.", "greeting": ["hi"], "voice": "", "extra": {"a": 1}}"#
        ))
        #expect(persona.name.isEmpty)
        #expect(persona.instructions == "Be brief.")
        #expect(persona.greeting.isEmpty)
        #expect(persona.voice == nil)
    }

    @Test("braces inside a string do not end the object")
    func bracesInStrings() {
        let text = #"Sure! {"instructions": "Say \"}\" and {then} stop."} and more {"#
        #expect(GeneratedPersona.firstJSONObject(in: text) == #"{"instructions": "Say \"}\" and {then} stop."}"#)
        #expect(GeneratedPersona.parse(text)?.instructions == #"Say "}" and {then} stop."#)
    }

    @Test("the avatar is drawn from the look, or from the name in words")
    func avatarPrompt() {
        #expect(GeneratedPersona(name: "x", instructions: "y", look: " chef hat ").avatarPrompt == "chef hat")
        #expect(GeneratedPersona(name: "Grumpy Chef", instructions: "y").avatarPrompt == "grumpy chef")
    }

    // MARK: - The consent

    @Test("an agreement counts only for the notice as it reads today")
    func consentIsVersioned() throws {
        let defaults = try #require(UserDefaults(suiteName: "PersonaGenerationTests.\(UUID().uuidString)"))
        let consent = PersonaGenerationConsent(defaults: defaults)
        #expect(!consent.isGiven)

        consent.give()
        #expect(consent.isGiven)
        #expect(defaults.integer(forKey: PersonaGenerationConsent.key) == PersonaGenerationConsent.version)

        defaults.set(PersonaGenerationConsent.version - 1, forKey: PersonaGenerationConsent.key)
        #expect(!PersonaGenerationConsent(defaults: defaults).isGiven)
    }
}

/// The avatars this device keeps, beside the personalities the robot keeps.
@Suite("Persona avatar store", .timeLimit(.minutes(1)))
struct PersonaAvatarStoreTests {
    private func withStore(_ body: (PersonaAvatarStore) async throws -> Void) async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PersonaAvatarStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(PersonaAvatarStore(root: root))
    }

    private static let robot = "reachy-mini|hw:0123456789abcdef"
    private static let chef = "user_personalities/grumpy_chef"
    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    /// `.stored` is frozen, so this is the record's shape on disk, spelled out.
    @Test("an avatar is stored as a versioned record with its keys inside")
    func storedFormat() async throws {
        try await withStore { store in
            await store.keep(Self.png, robot: Self.robot, persona: Self.chef)

            let file = store.url(robot: Self.robot, persona: Self.chef)
            let data = try Data(contentsOf: file)
            let record = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(Set(record.keys) == ["schema", "robot", "persona", "png"])
            #expect(record["schema"] as? Int == 1)
            #expect(record["robot"] as? String == Self.robot)
            #expect(record["persona"] as? String == Self.chef)
            #expect(record["png"] as? String == Self.png.base64EncodedString())
            // Digests, never the free text of a robot's or a personality's name.
            #expect(!file.path.contains("grumpy_chef"))
            #expect(await store.avatar(robot: Self.robot, persona: Self.chef) == Self.png)
        }
    }

    @Test("a record for another robot or of another schema reads as no avatar")
    func refusesForeignRecords() async throws {
        try await withStore { store in
            let target = store.url(robot: Self.robot, persona: Self.chef)
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let foreign = PersonaAvatarStore.Record(schema: 1, robot: "another", persona: Self.chef, png: Self.png)
            try JSONEncoder().encode(foreign).write(to: target)
            #expect(await store.avatar(robot: Self.robot, persona: Self.chef) == nil)

            let future = PersonaAvatarStore.Record(schema: 2, robot: Self.robot, persona: Self.chef, png: Self.png)
            try JSONEncoder().encode(future).write(to: target)
            #expect(await store.avatar(robot: Self.robot, persona: Self.chef) == nil)
        }
    }

    @Test("avatars are per robot, and prune keeps only the personalities the robot has")
    func perRobotAndPruned() async throws {
        try await withStore { store in
            let quiz = "user_personalities/quiz_host"
            await store.keep(Self.png, robot: Self.robot, persona: Self.chef)
            await store.keep(Self.png, robot: Self.robot, persona: quiz)
            await store.keep(Self.png, robot: "another", persona: Self.chef)

            await store.prune(robot: Self.robot, keeping: [quiz])

            #expect(await store.avatars(robot: Self.robot, personas: [Self.chef, quiz]) == [quiz: Self.png])
            #expect(await store.avatar(robot: "another", persona: Self.chef) == Self.png)

            await store.remove(robot: Self.robot, persona: quiz)
            #expect(await store.avatars(robot: Self.robot, personas: [quiz]).isEmpty)
        }
    }

    @Test("a record too large to be an avatar is not kept")
    func refusesOversized() async throws {
        try await withStore { store in
            let huge = Data(count: PersonaAvatarStore.maxRecordBytes)
            await store.keep(huge, robot: Self.robot, persona: Self.chef)
            #expect(await store.avatar(robot: Self.robot, persona: Self.chef) == nil)
        }
    }

    @Test("bytes that are not an image make no thumbnail")
    func thumbnailRefusesNonImages() {
        #expect(PersonaAvatarImage.thumbnail(of: Data("not an image".utf8)) == nil)
    }
}
