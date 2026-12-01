import Foundation
@testable import ReachyKit
import ReachyTestSupport
import Testing

/// A drop of central's event stream, with a live session and without one (#237).
///
/// Once the robot has offered, the session is between the two peers, so a drop of
/// this device's stream from central must not end it. Daemon 1.13.0 keeps such a
/// session on its side as well. Each test here goes red when the matching change is
/// undone in `CentralSignalingTransport` (checked by mutating it).
@Suite("Central signaling transport, a drop of central", .timeLimit(.minutes(1)))
struct CentralSignalingRecoveryTests {
    private static let started = #"{"type":"sessionStarted","peerId":"robot-1","sessionId":"s1"}"#
    private static let welcome = #"data: {"type":"welcome","peerId":"me"}"#
    private static let list = #"data: {"type":"list","producers":[{"peerId":"robot-1"}]}"#
    /// What daemon 1.13.0 puts in its producer meta.
    private static let livenessList =
        #"data: {"type":"list","producers":[{"peerId":"robot-1","meta":{"session_liveness":"peer"}}]}"#
    private static let offer = #"data: {"type":"peer","sessionId":"s1","sdp":{"type":"offer","sdp":"v=0 offer"}}"#
    private static let reasonlessEnd = #"data: {"type":"endSession","sessionId":"s1"}"#
    /// A reason that ends any session. After the line under test, it is the sign
    /// that the transport read that line.
    private static let stopping = #"data: {"type":"endSession","sessionId":"s1","reason":"robot_stopping"}"#

    private struct Rig {
        let transport: CentralSignalingTransport
        let session: URLSession
        let journal: ConnectionJournal

        var eventStreamsOpened: Int {
            StubURLProtocol.requests(for: session).count { $0.url?.path == "/events" }
        }

        var sessionsAskedFor: Int {
            StubURLProtocol.bodies(for: session)
                .compactMap { try? JSONDecoder().decode(SignalingMessage.self, from: $0) }
                .count { $0 == .startSession(peerID: "robot-1") }
        }

        func notes() async -> [String] {
            await journal.incidents.filter { $0.kind == .note }.compactMap(\.detail)
        }
    }

    /// One stub per `GET /events`, in order. The last one answers every later request.
    private func rig(_ streams: [StubURLProtocol.Stub], reconnectDelay: Duration = .milliseconds(10)) async -> Rig {
        let session = StubURLProtocol.makeSession(
            ["/send": .init(statusCode: 200, json: Self.started)],
            sequences: ["/events": streams]
        )
        let client = CentralRelayClient(
            configuration: .init(baseURL: URL(string: "https://central.example")!, clientName: "Test"),
            session: session,
            token: { "hf_token" }
        )
        let journal = await ConnectionJournal()
        let transport = CentralSignalingTransport(
            relay: client,
            robotPeerID: "robot-1",
            robotIdentity: nil,
            reconnectDelay: reconnectDelay,
            note: { await journal.note($0) }
        )
        return Rig(transport: transport, session: session, journal: journal)
    }

    /// Reads until `isDone` says so, or until the stream finishes.
    private func collect(
        _ transport: CentralSignalingTransport,
        until isDone: @escaping ([SignalingEvent]) -> Bool = { _ in false }
    ) async -> [SignalingEvent] {
        var received: [SignalingEvent] = []
        for await event in await transport.events() {
            received.append(event)
            if isDone(received) {
                break
            }
        }
        return received
    }

    private static func isEnd(_ event: SignalingEvent) -> Bool {
        switch event {
        case .sessionEnded, .failed: true
        default: false
        }
    }

    // MARK: - A drop of the stream

    /// The stream that brought the offer drops. The picture and the data channel do not
    /// go through central, so the session stays, and a new stream is opened behind it.
    @Test("a drop after the offer keeps the session and opens the stream again")
    func keepsAnOfferedSession() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.welcome, Self.list, Self.offer]),
            .init(statusCode: 200, lines: [Self.welcome, Self.list, Self.stopping], staysOpen: true),
        ])

        let events = await collect(rig.transport) { $0.contains(where: Self.isEnd) }

        #expect(events.contains(.offer(sessionID: "s1", sdp: "v=0 offer")))
        #expect(!events.contains(.sessionEnded(reason: nil)))
        // The second stream's own end for the session still arrives.
        #expect(events.last == .sessionEnded(reason: "robot_stopping"))
        #expect(rig.eventStreamsOpened == 2)
        // The producer list on the new stream asks for no second session.
        #expect(rig.sessionsAskedFor == 1)
        let notes = await rig.notes()
        #expect(notes.count == 2)
        #expect(notes.first?.contains("dropped") == true)
        #expect(notes.last?.contains("is back") == true)
    }

    /// A central that restarts answers 503 for a while. That is central away, not a
    /// refusal, and the session waits it out.
    @Test("a stream that central refuses for a while does not end the session")
    func waitsOutAnUnavailableCentral() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.list, Self.offer]),
            .init(statusCode: 503),
            .init(statusCode: 200, lines: [Self.welcome, Self.stopping], staysOpen: true),
        ])

        let events = await collect(rig.transport) { $0.contains(where: Self.isEnd) }

        #expect(events.last == .sessionEnded(reason: "robot_stopping"))
        #expect(rig.eventStreamsOpened == 3)
        let notes = await rig.notes()
        #expect(notes.last?.contains("after 2 attempt(s)") == true)
    }

    /// A refused token is the person's to fix, so it still ends the attempt and says so.
    @Test("a refused token on the new stream still ends the attempt")
    func reportsARefusedToken() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.list, Self.offer]),
            .init(statusCode: 401),
        ])

        let events = await collect(rig.transport)

        #expect(events.last == .failed(CentralSignalingTransport.describe(.unauthorized)))
        #expect(rig.eventStreamsOpened == 2)
    }

    /// Any other 4xx is a refusal as well: the same stream gets the same answer, so
    /// the consumer hears it rather than a retry every 8 s for as long as the peer lives.
    @Test("a stream that central refuses with a 4xx ends the attempt")
    func reportsAClientError() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.list, Self.offer]),
            .init(statusCode: 410),
        ])

        let events = await collect(rig.transport)

        #expect(events.last == .failed(CentralSignalingTransport.describe(.http(410))))
        #expect(rig.eventStreamsOpened == 2)
    }

    /// With nothing asked for, there is nothing to keep.
    @Test("with no session, a drop ends the attempt as before")
    func endsWithNoSession() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [#"data: {"type":"list","producers":[{"peerId":"someone-else"}]}"#]),
            .init(statusCode: 200, lines: [Self.list, Self.offer], staysOpen: true),
        ])

        let events = await collect(rig.transport)

        #expect(events == [.waitingForProducer, .sessionEnded(reason: nil)])
        #expect(rig.eventStreamsOpened == 1)
        #expect(await rig.notes().isEmpty)
    }

    /// The offer goes to the stream that asked. Once that stream is gone, a new one
    /// cannot bring it, so a session with no offer is not kept.
    @Test("a session asked for but not offered ends with the stream")
    func endsASessionWithNoOffer() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.list]),
            .init(statusCode: 200, lines: [Self.list, Self.offer], staysOpen: true),
        ])

        let events = await collect(rig.transport)

        #expect(events == [.sessionRequested, .sessionEnded(reason: nil)])
        #expect(rig.eventStreamsOpened == 1)
    }

    // MARK: - The wait

    @Test("the wait before a new stream doubles up to 8 s and no further")
    func boundsTheWait() {
        let waits = (-1 ... 6).map { CentralSignalingTransport.reconnectWait(first: .seconds(1), attempts: $0) }

        #expect(waits == [1, 1, 2, 4, 8, 8, 8, 8].map { Duration.seconds($0) })
    }

    /// The wait is long here on purpose: only a wait that ends on cancellation lets
    /// the test go on in time. The duration is the assertion, because a wait that
    /// ignored the cancellation would end the same way, 60 s later.
    @Test("the wait ends at once when the consumer goes away")
    func stopsWaitingWhenCancelled() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.list, Self.offer]),
            .init(statusCode: 200, lines: [Self.welcome], staysOpen: true),
        ], reconnectDelay: .seconds(60))
        let consumer = Task { await collect(rig.transport) }

        await waitUntil("the transport waits to open the stream again") {
            await rig.transport.isWaitingToReconnect
        }
        let cancelled = ContinuousClock.now
        consumer.cancel()
        await waitUntil("the wait is over") { await !rig.transport.isWaitingToReconnect }

        #expect(ContinuousClock.now - cancelled < .seconds(10))
        #expect(rig.eventStreamsOpened == 1)
        #expect(await !consumer.value.contains(.sessionEnded(reason: nil)))
    }

    // MARK: - An end with no reason

    /// Daemon 1.13.0 keeps a session whose peer link is live when central ends it with
    /// no reason, so this end of it stays too.
    @Test("an end with no reason leaves the session alone when the robot judges it on its link")
    func ignoresAnAdvisoryEnd() async {
        let rig = await rig([
            .init(
                statusCode: 200,
                lines: [Self.livenessList, Self.offer, Self.reasonlessEnd, Self.stopping],
                staysOpen: true
            ),
        ])

        let events = await collect(rig.transport) { $0.contains(where: Self.isEnd) }

        #expect(events.last == .sessionEnded(reason: "robot_stopping"))
        #expect(await rig.notes() == [CentralSignalingTransport.advisoryEndNote])
    }

    /// An older robot ends the session on such an end, so the transport does too.
    @Test("an end with no reason ends the session of a robot that does not say how it judges it")
    func endsForAnOlderRobot() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.list, Self.offer, Self.reasonlessEnd, Self.stopping], staysOpen: true),
        ])

        let events = await collect(rig.transport) { $0.contains(where: Self.isEnd) }

        #expect(events.last == .sessionEnded(reason: nil))
    }

    /// Before the offer there is no peer link, and the robot ends the session itself.
    @Test("an end with no reason before the offer ends the session")
    func endsBeforeTheOffer() async {
        let rig = await rig([
            .init(statusCode: 200, lines: [Self.livenessList, Self.reasonlessEnd, Self.stopping], staysOpen: true),
        ])

        let events = await collect(rig.transport) { $0.contains(where: Self.isEnd) }

        #expect(events.last == .sessionEnded(reason: nil))
    }
}

/// Polls the condition rather than sleeping a fixed time (project rule 7).
private func waitUntil(
    _ description: String,
    timeout: Duration = .seconds(10),
    _ condition: () async -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting until \(description)", sourceLocation: sourceLocation)
}
