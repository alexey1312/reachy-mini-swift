import CoreGraphics
import Foundation
import ImageIO
@testable import ReachyKit
import ReachyTestSupport
import Testing
import UniformTypeIdentifiers

/// Pollen's sticker Space, with the shapes read off its own code (`backend/app.py`,
/// revision 8b118c2): a queue, a job to follow, an image, and a gallery copy to discard.
@Suite("Sticker Space client", .timeLimit(.minutes(1)))
struct StickerSpaceClientTests {
    private static let base = URL(string: "https://sticker.example.hf.space")!

    /// Waits that the client asked for, in order. The client is handed this instead
    /// of a sleep, so a test spends no time and still sees the pace.
    private final class Pauses: @unchecked Sendable {
        private let lock = NSLock()
        private var waits: [Duration] = []

        var all: [Duration] {
            lock.withLock { waits }
        }

        func record(_ wait: Duration) {
            lock.withLock { waits.append(wait) }
        }
    }

    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [AvatarProgress] = []

        var all: [AvatarProgress] {
            lock.withLock { seen }
        }

        func record(_ progress: AvatarProgress) {
            lock.withLock { seen.append(progress) }
        }
    }

    private func makeClient(
        _ stubs: [String: StubURLProtocol.Stub],
        pauses: Pauses = Pauses(),
        deadline: Duration = .seconds(300)
    ) -> (StickerSpaceClient, URLSession) {
        let session = StubURLProtocol.makeSession(stubs)
        let client = StickerSpaceClient(
            baseURL: Self.base,
            session: session,
            pause: { pauses.record($0) },
            drawDeadline: deadline
        )
        return (client, session)
    }

    /// A 512 px sticker: a white disc on a transparent background.
    private static func sticker(side: Int = 512) throws -> Data {
        let context = try #require(CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: side / 4, y: side / 4, width: side / 2, height: side / 2))
        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private static func image(in png: Data) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private static let handle = #"{"job_id": "abc123", "status_url": "/api/jobs/abc123"}"#
    private static let done = #"""
    {"status": "done", "stage": null, "queue_size": 0, "id": "s1", "prompt": "chef hat",
     "png_url": "/api/community/s1.png", "svg_url": "/api/community/s1.svg",
     "delete_token": "tok", "detail": null, "retry_after_ms": 3000, "added_later": [1, 2]}
    """#

    private func drawingStubs(sticker: Data, job: String = done) -> [String: StubURLProtocol.Stub] {
        [
            "/api/queue": .init(statusCode: 200, json: #"{"queue_size": 2}"#),
            "/api/generate": .init(statusCode: 202, json: Self.handle),
            "/api/jobs/abc123": .init(statusCode: 200, json: job),
            "/api/community/s1.png": .init(statusCode: 200, data: sticker),
            "/api/community/s1": .init(statusCode: 200, json: #"{"ok": true}"#),
        ]
    }

    // MARK: - The avatar

    @Test("an avatar goes through the queue, the job and the image, and leaves the gallery")
    func drawsAndDiscards() async throws {
        let (client, session) = try makeClient(drawingStubs(sticker: Self.sticker(side: 2048)))
        let progress = Progress()

        let png = try await client.drawAvatar(look: "chef hat") { progress.record($0) }

        let image = try Self.image(in: png)
        #expect(image.width == PersonaAvatarImage.pixelSize)
        #expect(image.height == PersonaAvatarImage.pixelSize)
        // The sticker's transparency survives the shrink.
        #expect(![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo))
        #expect(progress.all.first == .queued(jobs: 2))

        let requests = StubURLProtocol.requests(for: session)
        #expect(requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" } == [
            "GET /api/queue",
            "POST /api/generate",
            "GET /api/jobs/abc123",
            "GET /api/community/s1.png",
            "DELETE /api/community/s1",
        ])
        #expect(requests.last?.value(forHTTPHeaderField: "X-Delete-Token") == "tok")
        // The Space reads no token, so none is sent to it.
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
        #expect(requests.allSatisfy { $0.url?.host == Self.base.host })

        let body = try #require(StubURLProtocol.bodies(for: session).dropFirst().first)
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["prompt"] as? String == "chef hat")
        #expect(sent["padding"] as? Double == 0.2)
    }

    /// The Space's older shape answered the POST with the image in it.
    @Test("an answer that already carries the image is not followed")
    func synchronousAnswer() async throws {
        var stubs = try drawingStubs(sticker: Self.sticker())
        stubs["/api/generate"] = .init(statusCode: 200, json: Self.done)
        let (client, session) = makeClient(stubs)

        _ = try await client.drawAvatar(look: "chef hat") { _ in }

        #expect(!StubURLProtocol.requests(for: session).contains { $0.url?.path == "/api/jobs/abc123" })
    }

    @Test("a job that waits is read at the Space's pace until the deadline")
    func followsThePaceThenTimesOut() async throws {
        let queued = #"{"status": "queued", "queue_size": 4, "png_url": null, "retry_after_ms": 5000}"#
        let pauses = Pauses()
        let progress = Progress()
        let session = try StubURLProtocol.makeSession(drawingStubs(sticker: Self.sticker(), job: queued))
        let client = StickerSpaceClient(baseURL: Self.base, session: session, pause: { delay in
            pauses.record(delay)
            StubURLProtocol.setStub(
                .init(statusCode: 200, lines: [], staysOpen: true),
                for: "/api/jobs/abc123",
                in: session
            )
        }, drawDeadline: .seconds(3))

        let start = ContinuousClock.now
        do {
            _ = try await client.drawAvatar(look: "chef hat") { progress.record($0) }
            Issue.record("The status request exceeded the deadline.")
        } catch let pending as StickerSpaceClient.PendingAvatar {
            #expect(pending.failure == .timedOut)
        }
        let elapsed = start.duration(to: .now)
        #expect(elapsed >= .seconds(3) && elapsed < .seconds(15))
        #expect(StubURLProtocol.requests(for: session).count { $0.url?.path == "/api/jobs/abc123" } == 2)
        #expect(pauses.all == [.seconds(5)])
        #expect(progress.all.contains(.queued(jobs: 4)))
    }

    @Test("a throttled job is read again with a growing wait, then reported as busy")
    func ridesOutThrottling() async throws {
        var stubs = try drawingStubs(sticker: Self.sticker())
        stubs["/api/jobs/abc123"] = .init(statusCode: 429, json: #"{"detail": "Rate limit exceeded."}"#)
        let pauses = Pauses()
        let (client, session) = makeClient(stubs, pauses: pauses)

        do {
            _ = try await client.drawAvatar(look: "chef hat") { _ in }
            Issue.record("The client exceeded the retry limit.")
        } catch let pending as StickerSpaceClient.PendingAvatar {
            #expect(pending.failure == .busy)
            StubURLProtocol.setStub(.init(statusCode: 200, json: Self.done), for: "/api/jobs/abc123", in: session)
            _ = try await pending.resume { _ in }
        }
        #expect(pauses.all == [3, 6, 12, 24, 30, 30].map { Duration.seconds($0) })
        let requests = StubURLProtocol.requests(for: session)
        #expect(requests.count { $0.httpMethod == "POST" } == 1)
        #expect(requests.last?.httpMethod == "DELETE")
        #expect(requests.last?.value(forHTTPHeaderField: "X-Delete-Token") == "tok")
    }

    @Test("a refused generation is busy for 429 and 503, and an HTTP failure otherwise")
    func refusedGeneration() async throws {
        for (status, expected) in [
            (429, StickerSpaceClient.Failure.busy),
            (503, .busy),
            (400, .http(400)),
        ] {
            var stubs = try drawingStubs(sticker: Self.sticker())
            stubs["/api/generate"] = .init(statusCode: status, json: #"{"detail": "no"}"#)
            let (client, _) = makeClient(stubs)
            await #expect(throws: expected) {
                try await client.drawAvatar(look: "chef hat") { _ in }
            }
        }
    }

    @Test("a job the Space gave up keeps its reason, and an overload reads as busy")
    func failedJob() async throws {
        let refused = #"{"status": "failed", "detail": "The prompt was flagged."}"#
        let (refusedClient, _) = try makeClient(drawingStubs(sticker: Self.sticker(), job: refused))
        await #expect(throws: StickerSpaceClient.Failure.jobFailed("The prompt was flagged.")) {
            try await refusedClient.drawAvatar(look: "chef hat") { _ in }
        }

        let overloaded = #"{"status": "failed", "detail": "The service is currently overloaded."}"#
        let (busyClient, _) = try makeClient(drawingStubs(sticker: Self.sticker(), job: overloaded))
        await #expect(throws: StickerSpaceClient.Failure.busy) {
            try await busyClient.drawAvatar(look: "chef hat") { _ in }
        }
    }

    @Test("an image on another host is not fetched, and the gallery copy still goes")
    func refusesAnotherHost() async throws {
        let elsewhere = Self.done.replacingOccurrences(
            of: "\"/api/community/s1.png\"",
            with: "\"https://elsewhere.example/api/community/s1.png\""
        )
        let (client, session) = try makeClient(drawingStubs(sticker: Self.sticker(), job: elsewhere))

        await #expect(throws: StickerSpaceClient.Failure.noAvatar) {
            try await client.drawAvatar(look: "chef hat") { _ in }
        }
        let requests = StubURLProtocol.requests(for: session)
        #expect(!requests.contains { $0.url?.host == "elsewhere.example" })
        #expect(requests.last?.httpMethod == "DELETE")
    }

    @Test("bytes that are not an image are no avatar, and the gallery copy still goes")
    func refusesWhatIsNotAnImage() async throws {
        var stubs = try drawingStubs(sticker: Self.sticker())
        stubs["/api/community/s1.png"] = .init(statusCode: 200, json: "<html>Space is sleeping</html>")
        let (client, session) = makeClient(stubs)

        await #expect(throws: StickerSpaceClient.Failure.noAvatar) {
            try await client.drawAvatar(look: "chef hat") { _ in }
        }
        #expect(StubURLProtocol.requests(for: session).last?.httpMethod == "DELETE")
    }

    @Test("the queue size is nil when the Space does not answer it")
    func queueSize() async {
        let (answering, _) = makeClient(["/api/queue": .init(statusCode: 200, json: #"{"queue_size": 3}"#)])
        #expect(await answering.queueSize() == 3)

        let (silent, _) = makeClient(["/api/queue": .init(statusCode: 503, json: "not json")])
        #expect(await silent.queueSize() == nil)
    }
}

// MARK: - The text

extension StickerSpaceClientTests {
    private static func completion(_ content: String) throws -> String {
        let envelope: [String: Any] = [
            "id": "x",
            "choices": [["index": 0, "message": ["role": "assistant", "content": content]]],
            "usage": ["total_tokens": 1],
        ]
        return try #require(String(bytes: JSONSerialization.data(withJSONObject: envelope), encoding: .utf8))
    }

    @Test("a personality is read out of a fenced answer, and the request names no model")
    func writesAPersona() async throws {
        let answer = """
        Here you go:
        ```json
        {"name": "Grumpy Chef", "greeting": "Bonjour.", "voice": "Coral", "look": "chef hat and apron",
         "instructions": "## IDENTITY\\nYou are a chef. Use {braces} freely."}
        ```
        """
        let (client, session) = try makeClient([
            "/api/chat/completions": .init(statusCode: 200, json: Self.completion(answer)),
        ])

        let persona = try await client.writePersona(idea: "  a grumpy chef  ", voices: ["alloy", "coral"])

        #expect(persona.name == "Grumpy Chef")
        #expect(persona.greeting == "Bonjour.")
        #expect(persona.voice == "Coral")
        #expect(persona.look == "chef hat and apron")
        #expect(persona.instructions == "## IDENTITY\nYou are a chef. Use {braces} freely.")

        let request = try #require(StubURLProtocol.requests(for: session).first)
        #expect(request.timeoutInterval >= 240)
        #expect(!request.httpShouldHandleCookies)
        #expect(!StickerSpaceClient.sharedSession.configuration.httpShouldSetCookies)
        #expect(StickerSpaceClient.sharedSession.configuration.httpCookieStorage == nil)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try #require(StubURLProtocol.bodies(for: session).first)
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["model"] == nil)
        let messages = try #require(sent["messages"] as? [[String: String]])
        #expect(messages.last?["content"] == "The idea: a grumpy chef")
        let format = try #require(sent["response_format"] as? [String: Any])
        let schema = try #require((format["json_schema"] as? [String: Any])?["schema"] as? [String: Any])
        let voice = try #require((schema["properties"] as? [String: Any])?["voice"] as? [String: Any])
        #expect(voice["enum"] as? [String] == ["alloy", "coral"])
    }

    @Test("the client joins text parts in order")
    func multipartText() async throws {
        let body = #"""
        {"choices":[{"message":{"content":[{"text":"{\"instructions\":\"Be "},{"type":"image"},{"text":"kind.\"}"}]}}]}
        """#
        let (client, _) = makeClient(["/api/chat/completions": .init(statusCode: 200, json: body)])
        let persona = try await client.writePersona(idea: "kind", voices: [])
        #expect(persona.instructions == "Be kind.")
    }

    @Test("a robot with no voices is asked for none")
    func noVoices() async throws {
        let (client, session) = try makeClient([
            "/api/chat/completions": .init(statusCode: 200, json: Self.completion(#"{"instructions": "Be kind."}"#)),
        ])

        let persona = try await client.writePersona(idea: "kind", voices: [])

        #expect(persona.voice == nil)
        let body = try #require(StubURLProtocol.bodies(for: session).first)
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let format = try #require(sent["response_format"] as? [String: Any])
        let schema = try #require((format["json_schema"] as? [String: Any])?["schema"] as? [String: Any])
        #expect((schema["properties"] as? [String: Any])?["voice"] == nil)
        #expect((schema["required"] as? [String])?.contains("voice") == false)
    }

    @Test("an answer that is not a personality is unreadable")
    func unreadableAnswers() async throws {
        for body in try [
            "not json",
            #"{"choices": []}"#,
            Self.completion("I cannot help with that."),
            Self.completion(#"{"name": "no_instructions"}"#),
            Self.completion(#"{"name": "half", "instructions": "cut off"#),
        ] {
            let (client, _) = makeClient(["/api/chat/completions": .init(statusCode: 200, json: body)])
            await #expect(throws: StickerSpaceClient.Failure.unreadableAnswer) {
                try await client.writePersona(idea: "anything", voices: [])
            }
        }
    }

    @Test("a busy text proxy is busy, and a refused request is an HTTP failure")
    func refusedText() async {
        let (busy, _) = makeClient(["/api/chat/completions": .init(statusCode: 429, json: #"{"detail": "busy"}"#)])
        await #expect(throws: StickerSpaceClient.Failure.busy) {
            try await busy.writePersona(idea: "anything", voices: [])
        }

        let (refused, _) = makeClient(["/api/chat/completions": .init(
            statusCode: 400,
            json: #"{"detail": "too long"}"#
        )])
        await #expect(throws: StickerSpaceClient.Failure.http(400)) {
            try await refused.writePersona(idea: "anything", voices: [])
        }
    }
}
