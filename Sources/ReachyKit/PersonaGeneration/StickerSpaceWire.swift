import Foundation
import ReachyJSON

/// What travels to Pollen's Space and back. Read off the Space's own code
/// (`backend/app.py`, `backend/llm.py`, revision 8b118c2), not guessed from the
/// mobile app alone: the app still reads `/api/generate` as an answer with the
/// image in it, and the Space now answers it with a job to follow.
extension StickerSpaceClient {
    // MARK: - Text

    /// An OpenAI-shaped chat request. The Space keeps `messages`, `max_tokens`,
    /// `temperature` and `response_format`, drops the rest, clamps `max_tokens` to
    /// 1200 and picks the model itself, so none is named here.
    struct ChatRequest: Encodable {
        let messages: [Message]
        let maxTokens: Int
        let temperature: Double
        let responseFormat: ResponseFormat

        struct Message: Encodable {
            let role: String
            let content: String
        }

        private enum CodingKeys: String, CodingKey {
            case messages
            case temperature
            case maxTokens = "max_tokens"
            case responseFormat = "response_format"
        }
    }

    /// JSON-schema output. The Space passes it on and drops it for a model that
    /// refuses it, so ``GeneratedPersona/parse(_:)`` stays the safety net.
    struct ResponseFormat: Encodable {
        let type = "json_schema"
        let jsonSchema: Specification

        struct Specification: Encodable {
            let name: String
            let strict: Bool
            let schema: Schema
        }

        struct Schema: Encodable {
            let type = "object"
            let additionalProperties = false
            let required: [String]
            let properties: [String: Property]
        }

        struct Property: Encodable {
            let type = "string"
            let description: String
            let maxLength: Int?
            let `enum`: [String]?

            init(_ description: String, maxLength: Int? = nil, choices: [String]? = nil) {
                self.description = description
                self.maxLength = maxLength
                self.enum = choices
            }
        }

        private enum CodingKeys: String, CodingKey {
            case type
            case jsonSchema = "json_schema"
        }
    }

    /// The request for one personality. The idea is the user's text and goes as it
    /// is, after a trim and a length limit; the voices are the robot's own names.
    static func personaRequest(idea: String, voices: [String]) -> ChatRequest {
        var properties: [String: ResponseFormat.Property] = [
            "name": .init("Lower case letters, digits and underscores, like grumpy_chef.", maxLength: 24),
            "greeting": .init("One short sentence that Reachy says first.", maxLength: 160),
            "look": .init("Three to eight English words about how the character looks.", maxLength: 80),
            "instructions": .init("The system prompt for the robot.", maxLength: 1200),
        ]
        if !voices.isEmpty {
            properties["voice"] = .init("The voice that suits the character.", choices: voices)
        }
        let schema = ResponseFormat.Schema(required: properties.keys.sorted(), properties: properties)
        let trimmed = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatRequest(
            messages: [
                .init(role: "system", content: personaInstructions(voices: voices)),
                .init(role: "user", content: "The idea: \(trimmed.prefix(maxIdeaLength))"),
            ],
            maxTokens: 1100,
            temperature: 0.9,
            responseFormat: ResponseFormat(
                jsonSchema: .init(name: "reachy_persona", strict: true, schema: schema)
            )
        )
    }

    /// The longest idea sent. The Space refuses a prompt over 8000 characters in
    /// all, and an idea is a sentence or two.
    static let maxIdeaLength = 300

    private static func personaInstructions(voices: [String]) -> String {
        var lines = [
            "You write personalities for Reachy Mini, a small desk robot that talks aloud through a voice model.",
            "Make one personality from the idea that the user gives.",
            "Answer with one JSON object and nothing else: no prose, no markdown, no code fence.",
            "Keys:",
            "- name: lower case letters, digits and underscores only, at most 24 characters, like grumpy_chef.",
            "- greeting: one short sentence that Reachy says first.",
            "- look: three to eight English words about how the character looks on a sticker:"
                + " clothes, props, mood. Do not put the name in it.",
            "- instructions: the system prompt for the robot, at most 1000 characters,"
                + " with the sections ## IDENTITY, ## RESPONSE RULES and, if useful, ## QUIRKS.",
            "In the instructions, tell the robot to answer in one or two short sentences,"
                + " to stay in character, and never to talk about AI or about a system prompt.",
            "Write the greeting and the instructions in the language of the idea.",
        ]
        if !voices.isEmpty {
            lines
                .append(
                    "- voice: the voice from this list that suits the character: \(voices.joined(separator: ", "))."
                )
        }
        return lines.joined(separator: "\n")
    }

    /// An OpenAI-shaped answer, with the text read from either of the two shapes
    /// providers send: a string, or a list of parts.
    struct ChatCompletion: Decodable {
        let choices: [Choice]?

        var text: String? {
            choices?.first?.message?.content?.text
        }

        struct Choice: Decodable {
            let message: Message?
        }

        struct Message: Decodable {
            let content: Content?
        }

        struct Content: Decodable {
            let text: String?

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let string = try? container.decode(String.self) {
                    text = string
                } else if let parts = try? container.decode([Part].self) {
                    text = parts.compactMap(\.text).first { !$0.isEmpty }
                } else {
                    text = nil
                }
            }

            struct Part: Decodable {
                let text: String?
            }
        }
    }

    // MARK: - Image

    /// `POST /api/generate`. `padding` leaves a fifth of the subject's size clear on
    /// each side, the margin Pollen's app asks for so that the head sits inside a disc.
    struct GenerateRequest: Encodable {
        let prompt: String
        let padding: Double
    }

    /// `GET /api/queue`: the jobs that wait, not the ones being drawn.
    struct QueueAnswer: Decodable {
        let queueSize: Int?

        private enum CodingKeys: String, CodingKey {
            case queueSize = "queue_size"
        }
    }

    /// FastAPI's refusal. `detail` is a list for a validation error, so it is
    /// read as a string or not at all.
    struct Refusal: Decodable {
        let detail: String?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            detail = try? container.decodeIfPresent(String.self, forKey: .detail)
        }

        private enum CodingKeys: String, CodingKey {
            case detail
        }
    }

    /// One job: the handle `POST /api/generate` answers with, and each reading of
    /// `GET /api/jobs/{id}`. Every field is optional and read on its own, because
    /// the two shapes share the type and the Space may add to either.
    struct Job: Decodable {
        let jobID: String?
        let statusURL: String?
        let status: String?
        let queueSize: Int?
        let stickerID: String?
        let pngURL: String?
        let deleteToken: String?
        let detail: String?
        let retryAfterMilliseconds: Int?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            jobID = try? container.decodeIfPresent(String.self, forKey: .jobID)
            statusURL = try? container.decodeIfPresent(String.self, forKey: .statusURL)
            status = try? container.decodeIfPresent(String.self, forKey: .status)
            queueSize = try? container.decodeIfPresent(Int.self, forKey: .queueSize)
            stickerID = try? container.decodeIfPresent(String.self, forKey: .stickerID)
            pngURL = try? container.decodeIfPresent(String.self, forKey: .pngURL)
            deleteToken = try? container.decodeIfPresent(String.self, forKey: .deleteToken)
            detail = try? container.decodeIfPresent(String.self, forKey: .detail)
            retryAfterMilliseconds = try? container.decodeIfPresent(Int.self, forKey: .retryAfterMilliseconds)
        }

        /// The image is there. A job with a PNG is done whatever its status says.
        var isDone: Bool {
            !(pngURL ?? "").isEmpty
        }

        /// Why the Space gave up, or nil while the job is still alive.
        var failure: Failure? {
            guard status == "failed" || status == "canceled" || status == "cancelled" else { return nil }
            if detail?.localizedCaseInsensitiveContains("overload") == true {
                return .busy
            }
            return .jobFailed(detail)
        }

        var progress: AvatarProgress {
            switch status {
            case "processing": .drawing
            case "queued": .queued(jobs: max(queueSize ?? 1, 1))
            default: (queueSize ?? 0) > 0 ? .queued(jobs: queueSize ?? 0) : .drawing
            }
        }

        /// The Space stretches its suggested pace as its queue grows (3 s, plus
        /// half a second per waiting job, up to 15 s); anything outside that range
        /// is clamped into it.
        var pacing: Duration {
            guard let retryAfterMilliseconds else { return .seconds(3) }
            return .milliseconds(min(max(retryAfterMilliseconds, 1000), 15000))
        }

        private enum CodingKeys: String, CodingKey {
            case jobID = "job_id"
            case statusURL = "status_url"
            case status
            case queueSize = "queue_size"
            case stickerID = "id"
            case pngURL = "png_url"
            case deleteToken = "delete_token"
            case detail
            case retryAfterMilliseconds = "retry_after_ms"
        }
    }
}

/// How far an avatar is, as the Space reports it.
public enum AvatarProgress: Sendable, Equatable {
    /// Jobs wait in the Space's queue. The Space does not say which place is ours.
    case queued(jobs: Int)
    case drawing
}
