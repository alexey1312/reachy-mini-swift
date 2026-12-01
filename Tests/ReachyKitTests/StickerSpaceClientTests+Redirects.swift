import Foundation
@testable import ReachyKit
import Testing

extension StickerSpaceClientTests {
    @Test("the client follows only redirects to the Space")
    func checksRedirects() async throws {
        let other = try SlowHTTPServer(delay: .zero) { _ in
            Issue.record("The client followed a redirect to another origin.")
            return "{}"
        }
        defer { other.stop() }
        let otherPort = try await other.readyPort()
        let otherURL = try #require(RobotAddress(host: "127.0.0.1", port: Int(otherPort)).httpURL(path: "/"))
        let server = try SlowHTTPServer(delay: .zero, redirect: { path in
            switch path {
            case "/api/queue": "/queue-result"
            case "/api/community/s1.png": otherURL.absoluteString
            default: nil
            }
        }, body: { path in
            switch path {
            case "/queue-result": #"{"queue_size":3}"#
            case "/api/generate": #"{"png_url":"/api/community/s1.png"}"#
            default: "{}"
            }
        })
        defer { server.stop() }
        let port = try await server.readyPort()
        let base = try #require(RobotAddress(host: "127.0.0.1", port: Int(port)).httpURL(path: "/"))
        let client = StickerSpaceClient(baseURL: base)
        #expect(await client.queueSize() == 3)
        await #expect(throws: StickerSpaceClient.Failure.http(307)) {
            try await client.drawAvatar(look: "chef hat") { _ in }
        }
    }
}
