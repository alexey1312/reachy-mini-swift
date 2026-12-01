import Foundation
import os
import ReachyJSON

/// Pollen's Reachy Sticker Generator, a public Hugging Face Space
/// (`pollen-robotics/reachy-sticker-generator`): it writes a personality from an
/// idea and draws an avatar for it.
///
/// Read from Pollen's mobile app (`features/personalities/`) as a specification,
/// and checked against the Space's own code at revision 8b118c2:
///
/// - `POST /api/chat/completions` is an OpenAI-shaped proxy that spends the Space's
///   own fal.ai key: OpenRouter, Google Gemini 2.5 Flash first, with Gemini 2.5
///   Flash Lite and OpenAI GPT-4o mini behind it. 40 calls per IP in ten minutes.
/// - `GET /api/queue` answers `{queue_size}`.
/// - `POST /api/generate` answers 202 with a job, and `GET /api/jobs/{id}` answers
///   it with `png_url` once it is drawn. The image comes from fal.ai (Google's Nano
///   Banana 2, BRIA background removal, Recraft vectorizing). Ten per IP in ten
///   minutes, and a 429 once 32 jobs wait.
/// - **No route reads a token, and the Space is public.** Pollen's app sends the
///   user's Hugging Face token all the same, for a Space it calls private. This one
///   sends none: the account's token carries `write-repos` and `manage-repos`, and
///   a third party's Space has no use for either.
/// - **Every image goes to a public gallery** with the prompt that drew it
///   (`tfrere/reachy-sticker-gallery`, pushed every five minutes). The finished job
///   hands its creator a delete token, and ``drawAvatar(look:progress:)`` spends it
///   as soon as the image is on this device.
///
/// The session disables cookies.
public struct StickerSpaceClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://pollen-robotics-reachy-sticker-generator.hf.space")!
    /// The Space's own page, for a reader who wants to see what it is.
    public static let pageURL = URL(string: "https://huggingface.co/spaces/pollen-robotics/reachy-sticker-generator")!

    /// In English, like `JSAppCatalogue.Failure`: a screen says what each means in its own words.
    public enum Failure: Error, Equatable, LocalizedError {
        /// A 429 or a 5xx, or a job the Space gave up because it was overloaded.
        case busy
        case http(Int)
        /// The text was not a personality, or a reply was not the Space's JSON.
        case unreadableAnswer
        /// The Space gave up on the job, with its own words when it gave any.
        case jobFailed(String?)
        case timedOut
        /// The job ended without an image this device can read.
        case noAvatar

        public var errorDescription: String? {
            switch self {
            case .busy: "The sticker Space is busy"
            case let .http(status): "The sticker Space answered HTTP \(status)"
            case .unreadableAnswer: "The sticker Space sent an answer that is not a personality"
            case let .jobFailed(detail): "The sticker Space could not draw the avatar: \(detail ?? "no reason")"
            case .timedOut: "The sticker Space did not finish in time"
            case .noAvatar: "The sticker Space sent no image"
            }
        }
    }

    /// One ephemeral session for every client: no cookie and no cache reach the
    /// Space, and a client built on each render of a screen costs no session of its own.
    public static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    /// Consecutive throttled or failed readings of a job before it counts as lost:
    /// the job is likely still alive while its status route is throttled.
    static let transientBudget = 6

    private static let log = Logger(subsystem: "com.alexey1312.ReachyMini", category: "StickerSpaceClient")

    private let baseURL: URL
    private let session: URLSession
    private let pause: @Sendable (Duration) async throws -> Void
    private let drawDeadline: Duration

    /// - Parameters:
    ///   - pause: How a wait between two readings of a job is spent. A test hands
    ///     a closure that records the requested delay.
    ///   - drawDeadline: The Space sizes its queue so a job ends within five minutes.
    public init(
        baseURL: URL = defaultBaseURL,
        session: URLSession = sharedSession,
        pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        drawDeadline: Duration = .seconds(300)
    ) {
        self.baseURL = baseURL
        self.session = session
        self.pause = pause
        self.drawDeadline = drawDeadline
    }

    // MARK: - Text

    /// Writes one personality from a short idea. `voices` are the robot's own, so
    /// the model picks from the voices the robot can speak with.
    public func writePersona(idea: String, voices: [String]) async throws -> GeneratedPersona {
        guard let url = url(path: "/api/chat/completions") else { throw Failure.http(-1) }
        // Allow 60 seconds for each of three providers and one retry without a schema.
        var request = URLRequest(url: url, timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCodec.web.encode(Self.personaRequest(idea: idea, voices: voices))
        let (data, response) = try await send(request)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.failure(status: response.statusCode, body: data)
        }
        guard let text = try? JSONCodec.web.decode(ChatCompletion.self, from: data).text,
              let persona = GeneratedPersona.parse(text)
        else { throw Failure.unreadableAnswer }
        return persona
    }

    // MARK: - Image

    /// How many jobs wait, or nil when the Space did not say.
    public func queueSize() async -> Int? {
        guard let url = url(path: "/api/queue"),
              let answer = try? await send(URLRequest(url: url, timeoutInterval: 20)),
              (200 ..< 300).contains(answer.1.statusCode)
        else { return nil }
        return try? JSONCodec.web.decode(QueueAnswer.self, from: answer.0).queueSize
    }

    /// Draws an avatar from a few words about how the character looks, and answers
    /// it as a small PNG (``PersonaAvatarImage/pixelSize`` on its longer side).
    ///
    /// The Space's own image is 2048 px and about 5 MB, so it is shrunk here. Its
    /// SVG is not used: this app does not render SVG, and the PNG is what any view
    /// can draw. Once the image is here, the gallery copy is discarded, whether or
    /// not the image could be read.
    public func drawAvatar(look: String, progress: @escaping @Sendable (AvatarProgress) -> Void) async throws -> Data {
        let prompt = String(look.trimmingCharacters(in: .whitespacesAndNewlines).prefix(GeneratedPersona.maxLookLength))
        guard !prompt.isEmpty else { throw Failure.noAvatar }
        let waiting = await queueSize() ?? 0
        progress(waiting > 0 ? .queued(jobs: waiting) : .drawing)
        let handle = try await submit(prompt)
        return try await finish(handle, progress: progress)
    }

    /// Retry reads the accepted job again so the client can remove its gallery image.
    public struct PendingAvatar: Error {
        public let failure: Failure
        public let resume: @Sendable (@escaping @Sendable (AvatarProgress) -> Void) async throws -> Data
    }

    private func pending(_ handle: Job, failure: Failure) -> PendingAvatar {
        PendingAvatar(failure: failure) { progress in try await finish(handle, progress: progress) }
    }

    private func finish(_ handle: Job, progress: @escaping @Sendable (AvatarProgress) -> Void) async throws -> Data {
        let job = handle.isDone ? handle : try await follow(handle, progress: progress)
        guard let pngURL = job.pngURL.flatMap(sameOriginURL) else {
            await discard(job)
            throw Failure.noAvatar
        }
        let original: Data
        do {
            original = try await download(pngURL)
        } catch {
            await discard(job)
            throw error
        }
        await discard(job)
        guard let small = PersonaAvatarImage.thumbnail(of: original) else { throw Failure.noAvatar }
        return small
    }

    private func submit(_ prompt: String) async throws -> Job {
        guard let url = url(path: "/api/generate") else { throw Failure.http(-1) }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONCodec.web.encode(GenerateRequest(prompt: prompt, padding: 0.2))
        let (data, response) = try await send(request)
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.failure(status: response.statusCode, body: data)
        }
        guard let job = try? JSONCodec.web.decode(Job.self, from: data) else { throw Failure.unreadableAnswer }
        return job
    }

    /// Reads the job until it is drawn, at the pace the Space asks for, and rides
    /// out a short run of throttled readings.
    private func follow(_ handle: Job, progress: @escaping @Sendable (AvatarProgress) -> Void) async throws -> Job {
        guard let statusURL = statusURL(for: handle) else { throw Failure.unreadableAnswer }
        return try await withThrowingTaskGroup(of: Job.self) { group in
            group.addTask {
                try await Task.sleep(for: drawDeadline)
                throw pending(handle, failure: .timedOut)
            }
            group.addTask {
                try await poll(handle, at: statusURL, progress: progress)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func poll(
        _ handle: Job,
        at statusURL: URL,
        progress: @Sendable (AvatarProgress) -> Void
    ) async throws -> Job {
        var transient = 0
        while true {
            try Task.checkCancellation()
            let wait: Duration
            switch try await read(statusURL, progress: progress) {
            case let .done(job):
                return job
            case let .waiting(pacing):
                transient = 0
                wait = pacing
            case .transient:
                transient += 1
                guard transient <= Self.transientBudget else {
                    throw pending(handle, failure: .busy)
                }
                wait = Self.backoff(after: transient)
            }
            try await pause(wait)
        }
    }

    private enum Reading {
        case done(Job)
        case waiting(Duration)
        case transient
    }

    private func read(_ url: URL, progress: @Sendable (AvatarProgress) -> Void) async throws -> Reading {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await send(URLRequest(url: url, timeoutInterval: 20))
        } catch let error as URLError where error.code != .cancelled {
            return .transient
        }
        switch response.statusCode {
        case 200 ..< 300:
            guard let job = try? JSONCodec.web.decode(Job.self, from: data) else { throw Failure.unreadableAnswer }
            if job.isDone {
                return .done(job)
            }
            if let failure = job.failure {
                throw failure
            }
            progress(job.progress)
            return .waiting(job.pacing)
        case 429, 500...:
            return .transient
        default:
            throw Self.failure(status: response.statusCode, body: data)
        }
    }

    private func download(_ url: URL) async throws -> Data {
        let (data, response) = try await send(URLRequest(url: url, timeoutInterval: 60))
        guard (200 ..< 300).contains(response.statusCode) else {
            throw Self.failure(status: response.statusCode, body: data)
        }
        return data
    }

    /// Takes the image out of the Space's public gallery. Best effort: a failure is
    /// logged, because the avatar is here and the reader has nothing to do about it.
    private func discard(_ job: Job) async {
        guard let id = job.stickerID, Self.isSafeSegment(id),
              let token = job.deleteToken, !token.isEmpty,
              let url = url(path: "/api/community/\(id)")
        else { return }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "DELETE"
        request.setValue(token, forHTTPHeaderField: "X-Delete-Token")
        do {
            let (_, response) = try await send(request)
            if !(200 ..< 300).contains(response.statusCode) {
                Self.log.warning("The gallery kept an avatar: HTTP \(response.statusCode, privacy: .public)")
            }
        } catch {
            Self.log
                .warning("Could not take an avatar out of the gallery: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Plumbing

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.httpShouldHandleCookies = false
        let (data, response) = try await session.data(for: request, delegate: Redirects(baseURL: baseURL))
        guard let http = response as? HTTPURLResponse else { throw Failure.http(-1) }
        return (data, http)
    }

    private func url(path: String) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        components.path = path
        components.query = nil
        return components.url
    }

    /// The job's own status route when it names one on this Space, else
    /// `/api/jobs/{job_id}`.
    private func statusURL(for job: Job) -> URL? {
        if let named = job.statusURL.flatMap(sameOriginURL) {
            return named
        }
        guard let id = job.jobID, Self.isSafeSegment(id) else { return nil }
        return url(path: "/api/jobs/\(id)")
    }

    /// A URL the Space sent, resolved against the Space and refused when it leads
    /// anywhere else: this device fetches what the Space names, and only from the Space.
    private func sameOriginURL(_ string: String) -> URL? {
        Self.sameOriginURL(string, baseURL: baseURL)
    }

    private static func sameOriginURL(_ string: String, baseURL: URL) -> URL? {
        guard let resolved = URL(string: string, relativeTo: baseURL)?.absoluteURL,
              let target = URLComponents(url: resolved, resolvingAgainstBaseURL: false),
              let base = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              target.scheme == base.scheme, target.host == base.host, target.port == base.port
        else { return nil }
        return resolved
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        let baseURL: URL

        init(baseURL: URL) {
            self.baseURL = baseURL
        }

        func urlSession(
            _: URLSession,
            task _: URLSessionTask,
            willPerformHTTPRedirection _: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            guard let url = request.url, sameOriginURL(url.absoluteString, baseURL: baseURL) != nil else { return nil }
            return request
        }
    }

    /// An id the Space made: letters, digits, `-` and `_`. Anything else would be
    /// a path of its own.
    static func isSafeSegment(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 64 && text.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
        }
    }

    static func failure(status: Int, body: Data) -> Failure {
        let detail = try? JSONCodec.web.decode(Refusal.self, from: body).detail
        if status == 429 || status >= 500 || detail?.localizedCaseInsensitiveContains("overload") == true {
            return .busy
        }
        return .http(status)
    }

    /// 3 s, doubled per failure, never more than 30 s.
    static func backoff(after failures: Int) -> Duration {
        .seconds(min(30, 3 * (1 << max(0, min(failures - 1, 4)))))
    }
}
