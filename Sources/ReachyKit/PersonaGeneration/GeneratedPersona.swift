import Foundation
import ReachyJSON

/// A personality that Pollen's Space wrote from a short idea, before it becomes a draft.
///
/// The text comes from a language model, so it is read defensively: the answer may
/// wrap the object in prose or a code fence, a field may be missing or of the wrong
/// type, and the name may break the app's rule. Only the instructions are required;
/// everything else has a fallback, and ``draft(voices:taken:idea:)`` makes what is
/// left fit the robot.
public struct GeneratedPersona: Sendable, Equatable {
    /// The name as the model wrote it. ``draft(voices:taken:idea:)`` repairs it.
    public let name: String
    public let instructions: String
    public let greeting: String
    /// The voice as the model wrote it. ``draft(voices:taken:idea:)`` maps it onto the robot's list.
    public let voice: String?
    /// A few English words about how the personality looks. The avatar is drawn from them,
    /// so the idea itself never reaches the image pipeline or its public gallery.
    public let look: String

    public init(name: String, instructions: String, greeting: String = "", voice: String? = nil, look: String = "") {
        self.name = name
        self.instructions = instructions
        self.greeting = greeting
        self.voice = voice
        self.look = look
    }

    static let maxNameLength = 32
    static let maxInstructionsLength = 4000
    static let maxGreetingLength = 300
    static let maxLookLength = 120

    /// What the avatar is drawn from: the look, or the name in words when the model gave none.
    public var avatarPrompt: String {
        let look = look.trimmingCharacters(in: .whitespacesAndNewlines)
        guard look.isEmpty else { return look }
        return ConversationPersonaDraft.repairedName(name).replacingOccurrences(of: "_", with: " ")
    }

    /// The draft the editor shows: a name the app accepts and no other personality has,
    /// and the robot's own spelling of the voice, or the app's default voice.
    public func draft(voices: [String], taken: Set<String>, idea: String) -> ConversationPersonaDraft {
        let candidates = [name, look, idea].map(ConversationPersonaDraft.repairedName)
        let base = candidates.first { !$0.isEmpty } ?? "personality"
        return ConversationPersonaDraft(
            name: Self.unique(base, taken: taken),
            instructions: instructions,
            greeting: greeting,
            voice: Self.voice(voice, in: voices)
        )
    }

    /// The robot's spelling of the voice the model named, or nil for the app's default.
    ///
    /// Nil also when the robot has no such voice: a profile that names a voice the
    /// robot does not have is one the app cannot speak with.
    static func voice(_ named: String?, in voices: [String]) -> String? {
        guard let needle = named?.trimmingCharacters(in: .whitespacesAndNewlines), !needle.isEmpty else { return nil }
        return voices.first { $0.caseInsensitiveCompare(needle) == .orderedSame }
    }

    /// The name with `_2`, `_3` and so on after it until no personality has it:
    /// a save that does not overwrite is refused with `profile_exists` otherwise.
    static func unique(_ base: String, taken: Set<String>) -> String {
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base)_\(number)") {
            number += 1
        }
        return "\(base)_\(number)"
    }
}

public extension ConversationPersonaDraft {
    /// A name the app accepts, made from free text: transliterated to Latin letters,
    /// without accents, in lower case, with one `_` for each run of anything else.
    /// Empty when nothing of the text survives.
    static func repairedName(_ text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        var name = ""
        var separates = false
        for scalar in plain.lowercased().unicodeScalars {
            guard scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) else {
                separates = true
                continue
            }
            if separates, !name.isEmpty {
                name.append("_")
            }
            separates = false
            name.unicodeScalars.append(scalar)
        }
        var clamped = String(name.prefix(GeneratedPersona.maxNameLength))
        while clamped.hasSuffix("_") {
            clamped.removeLast()
        }
        return clamped
    }
}

extension GeneratedPersona {
    /// Reads the model's answer: the first JSON object in it, whatever surrounds it.
    /// Nil when there is no object, or when it has no instructions.
    static func parse(_ text: String) -> GeneratedPersona? {
        guard let object = firstJSONObject(in: text),
              let fields = try? JSONCodec.web.decode(Fields.self, from: Data(object.utf8))
        else { return nil }
        let instructions = clamp(fields.instructions, to: maxInstructionsLength)
        guard !instructions.isEmpty else { return nil }
        let voice = clamp(fields.voice, to: maxNameLength)
        return GeneratedPersona(
            name: clamp(fields.name, to: maxNameLength * 2),
            instructions: instructions,
            greeting: clamp(fields.greeting, to: maxGreetingLength),
            voice: voice.isEmpty ? nil : voice,
            look: clamp(fields.look, to: maxLookLength)
        )
    }

    /// The first balanced `{…}` in the text, with braces inside strings left alone.
    /// Models put an object inside a code fence or after a sentence, and
    /// `response_format` asks for no such thing but cannot stop it.
    static func firstJSONObject(in text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var scanner = BraceScanner()
        var index = start
        while index < text.endIndex {
            if scanner.closes(at: text[index]) {
                return String(text[start ... index])
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// Counts braces outside strings, one character at a time.
    private struct BraceScanner {
        private var depth = 0
        private var inString = false
        private var escaped = false

        /// True when this character closes the outermost object.
        mutating func closes(at character: Character) -> Bool {
            if inString {
                read(inString: character)
                return false
            }
            switch character {
            case "\"":
                inString = true
            case "{":
                depth += 1
            case "}":
                depth -= 1
                return depth == 0
            default:
                break
            }
            return false
        }

        private mutating func read(inString character: Character) {
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                inString = false
            }
        }
    }

    private static func clamp(_ value: String?, to length: Int) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String(trimmed.prefix(length)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every field on its own, so a number where a string belongs costs that field
    /// and not the personality.
    struct Fields: Decodable {
        let name: String?
        let instructions: String?
        let greeting: String?
        let voice: String?
        let look: String?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try? container.decodeIfPresent(String.self, forKey: .name)
            instructions = try? container.decodeIfPresent(String.self, forKey: .instructions)
            greeting = try? container.decodeIfPresent(String.self, forKey: .greeting)
            voice = try? container.decodeIfPresent(String.self, forKey: .voice)
            look = try? container.decodeIfPresent(String.self, forKey: .look)
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case instructions
            case greeting
            case voice
            case look
        }
    }
}
