import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// What conversation app 1.2.0 adds to the record: its own history of the run, read on
/// every opening, and its word that it ended the conversation itself.
@MainActor
@Suite("Conversation history", .timeLimit(.minutes(1)))
struct ConversationHistoryTests {
    private static let app = RobotApp.preview(
        name: "reachy_mini_conversation_app",
        installed: true,
        customAppURL: "http://0.0.0.0:7860/"
    )

    private func session() -> RobotSession {
        .preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
    }

    private func model(
        configuration: ConversationModel.Configuration = ConversationModel.Configuration(),
        events: @escaping ConversationModel.Events = { _, _ in AsyncStream { $0.finish() } },
        history: @escaping ConversationModel.ReadHistory = { _, _ in [] }
    ) -> ConversationModel {
        ConversationModel(
            configuration: configuration,
            events: events,
            readStatus: { _, _ in ConversationBackendStatus(canProceed: true, isConnected: true) },
            readMicrophone: { _, _ in false },
            setMicrophone: { _, _, muted in muted },
            interruptConversation: { _, _ in },
            say: { _, _, _ in },
            readHistory: history
        )
    }

    private func line(_ text: String, _ sequence: Int, role: ConversationRole = .user) -> ConversationLine {
        ConversationLine(role: role, text: text, sequence: sequence)
    }

    // MARK: Backfill

    /// The screen opened after the conversation started. The app's record is what it
    /// missed, and it goes in before anything heard live.
    @Test("an opening reads the app's record into the transcript")
    func backfillsOnOpening() async {
        let (stream, continuation) = AsyncStream.makeStream(of: ConversationEvent.self)
        let recorded = [line("Hello", 1), line("Hi there", 2, role: .assistant)]
        let model = model(events: { _, _ in stream }, history: { _, _ in recorded })
        let observer = Task { await model.observe(app: Self.app, session: session()) }
        defer { observer.cancel() }

        continuation.yield(.opened)
        await waitUntil("the record is in") { model.entries.count == 2 }

        #expect(model.entries.map(\.text) == ["Hello", "Hi there"])
        #expect(model.keepsHistory == true)
        continuation.finish()
    }

    /// Over the LAN the feed says that it opened only with the app's first frame, and a
    /// muted robot that says nothing sends none. The record is read all the same.
    @Test("the record is read before the feed says that it opened")
    func backfillsBeforeAFrame() async {
        let (stream, continuation) = AsyncStream.makeStream(of: ConversationEvent.self)
        let recorded = [line("Hello", 1), line("Hi there", 2, role: .assistant)]
        let model = model(events: { _, _ in stream }, history: { _, _ in recorded })
        let observer = Task { await model.observe(app: Self.app, session: session()) }
        defer { observer.cancel() }

        await waitUntil("the record is in") { model.entries.count == 2 }

        #expect(model.entries.map(\.text) == ["Hello", "Hi there"])
        continuation.finish()
    }

    /// A line can arrive live while the history is on its way. It is one line, not two.
    @Test("a line heard live and recorded is drawn once")
    func mergesWithoutDuplicates() {
        let model = model()
        model.receive(.transcript(line("Hello", 1)))

        model.merge(history: [line("Hello", 1), line("Hi there", 2, role: .assistant)])

        #expect(model.entries.map(\.text) == ["Hello", "Hi there"])
    }

    /// The record can arrive before the live frame of the same line. The late frame
    /// adds nothing, and it completes the row that was still being heard.
    @Test("a live line the record already put in is drawn once")
    func lateLiveLineIsDrawnOnce() {
        let model = model()
        model.receive(.transcript(ConversationLine(role: .user, text: "Hel", isFinal: false)))
        model.merge(history: [line("Hello", 1)])

        model.receive(.transcript(line("Hello", 1)))

        #expect(model.entries.map(\.text) == ["Hello"])
    }

    /// Clear can remove the line between its record and its late live frame. The frame
    /// must not put the cleared line back.
    @Test("a late live line that Clear removed does not come back")
    func lateLiveLineStaysCleared() {
        let model = model()
        model.merge(history: [line("Hello", 1)])
        model.clear()

        model.receive(.transcript(line("Hello", 1)))

        #expect(model.entries.isEmpty)
    }

    /// The record comes back after lines already on screen. Its older lines go first.
    @Test("recorded lines take their place by number")
    func ordersBySequence() {
        let model = model()
        model.receive(.transcript(line("third", 30)))

        model.merge(history: [line("first", 10), line("second", 20), line("third", 30)])

        #expect(model.entries.map(\.text) == ["first", "second", "third"])
    }

    /// A line still being heard has no number and stays last.
    @Test("a line still being heard stays below the record")
    func keepsAPartialLineLast() {
        let model = model()
        model.receive(.transcript(ConversationLine(role: .user, text: "Wha", isFinal: false)))

        model.merge(history: [line("Hello", 1)])

        #expect(model.entries.map(\.text) == ["Hello", "Wha"])
    }

    /// A message typed while the first reading was on its way has no number. What the
    /// record holds was said before the screen listened, so it goes above that message.
    @Test("the first reading goes above a message typed before it arrived")
    func firstReadingGoesAboveATypedMessage() {
        let model = model()
        model.appendTyped("happy birthday")

        model.merge(history: [line("Hello", 1), line("Hi there", 2, role: .assistant)])

        #expect(model.entries.map(\.text) == ["Hello", "Hi there", "happy birthday"])
    }

    /// The answer to the typed message arrived live, with a number. The older lines
    /// still go above the typed message, and not between it and its answer.
    @Test("the first reading does not split a typed message from its answer")
    func firstReadingKeepsTheAnswerBelowTheTypedMessage() {
        let model = model()
        model.appendTyped("happy birthday")
        model.receive(.transcript(line("Many happy returns!", 3, role: .assistant)))

        model.merge(history: [line("Hello", 1), line("Hi there", 2, role: .assistant)])

        #expect(model.entries.map(\.text) == ["Hello", "Hi there", "happy birthday", "Many happy returns!"])
    }

    /// The feed dropped in the middle of a sentence, and the app recorded the whole
    /// sentence while it was down. The cut-off row goes, and the sentence is drawn once.
    @Test("a row cut off by a drop goes when the record completes it")
    func dropsACutOffRow() {
        let model = model()
        model.receive(.opened)
        model.receive(.transcript(line("Hi", 1, role: .assistant)))
        model.receive(.transcript(ConversationLine(role: .user, text: "Good mor", isFinal: false)))
        model.receive(.closed)
        model.receive(.opened)

        model.merge(history: [line("Hi", 1, role: .assistant), line("Good morning", 2)])

        #expect(model.entries.map(\.text) == ["Hi", "Good morning"])
    }

    /// The relay opens its feed once, so a reading lost on the way is not asked for by
    /// a later opening. The model asks again itself.
    @Test("a reading lost on the way is asked for again")
    func retriesALostReading() async {
        var configuration = ConversationModel.Configuration()
        configuration.retryInterval = .milliseconds(1)
        let attempts = Count()
        let model = model(configuration: configuration, history: { _, _ in
            attempts.value += 1
            guard attempts.value > 1 else { throw ConversationFailure.timedOut }
            return [line("Hello", 1)]
        })

        await model.backfill(app: Self.app, session: session())

        #expect(model.entries.map(\.text) == ["Hello"])
        #expect(model.keepsHistory == true)
        #expect(attempts.value == 2)
    }

    /// The record of an app before 1.2.0 does not exist. The transcript is unchanged,
    /// and the screen goes on saying that lost lines are lost.
    @Test("an app with no history leaves the transcript alone")
    func olderAppKeepsNoHistory() async {
        let model = model(history: { _, _ in throw ConversationFailure.methodNotFound })
        model.receive(.transcript(line("Hello", 1)))

        await model.backfill(app: Self.app, session: session())

        #expect(model.entries.map(\.text) == ["Hello"])
        #expect(model.keepsHistory == false)
        #expect(model.lastError == nil)
    }

    /// Clear removes what is on screen. The app's record still holds those lines, and
    /// the next opening must not put them back.
    @Test("a cleared line does not come back with the record")
    func clearHoldsAgainstTheRecord() {
        let model = model()
        model.receive(.transcript(line("Hello", 1)))
        model.receive(.transcript(line("Hi there", 2, role: .assistant)))

        model.clear()
        model.merge(history: [line("Hello", 1), line("Hi there", 2, role: .assistant), line("Next", 3)])

        #expect(model.entries.map(\.text) == ["Next"])
    }

    // MARK: Gaps

    /// The record is continuous, so when it holds the line before a gap, nothing final
    /// was lost there.
    @Test("a gap the record fills goes")
    func dropsAFilledGap() {
        let model = model()
        model.receive(.opened)
        model.receive(.transcript(line("Hello", 1)))
        model.receive(.closed)
        model.receive(.opened)

        model.merge(history: [line("Hello", 1), line("said while away", 2)])

        #expect(model.entries.map(\.text) == ["Hello", "said while away"])
    }

    /// The app keeps 200 events. A line before the gap that fell out of that window says
    /// the record does not reach back that far, so the gap is still a gap.
    @Test("a gap the record does not reach stays")
    func keepsAnUnfilledGap() {
        let model = model()
        model.receive(.opened)
        model.receive(.transcript(line("Hello", 1)))
        model.receive(.closed)
        model.receive(.opened)

        model.merge(history: [line("much later", 500)])

        #expect(model.entries.map(\.text).count == 3)
        if case .gap = model.entries[1].kind {} else {
            Issue.record("expected the gap to stay between the two lines")
        }
    }

    /// The reply was taken before the feed dropped, and arrived after it. It holds the
    /// line before the new gap and nothing of the outage, so the gap stays.
    @Test("a reply older than a drop does not remove the drop's gap")
    func keepsAGapThatCameDuringTheReading() async {
        let reference = ModelReference()
        let model = model(history: { _, _ in
            // The feed drops while the reply is on its way.
            reference.model?.receive(.closed)
            return [line("Hello", 1)]
        })
        reference.model = model
        model.receive(.opened)
        model.receive(.transcript(line("Hello", 1)))

        await model.backfill(app: Self.app, session: session())

        #expect(model.entries.map(\.kind) == [.spoken(.user), .gap])
    }

    // MARK: The app ending the conversation

    /// The app says so before it goes to sleep and stops, so the reader learns it before
    /// the poll notices the app gone.
    @Test("an ended phase closes the conversation and says why")
    func endedBySleep() {
        let model = model()
        model.receive(.opened)
        model.receive(.transcript(line("Goodnight", 1)))

        model.receive(.ended(reason: "sleep"))

        #expect(model.phase == .unavailable(.appStopped))
        #expect(model.entries.last?.kind == .ended(.conversationEnded))
        #expect(model.entries.last?.text.contains("went to sleep") == true)
    }

    /// The app's last frames arrive between its word and its exit. They must not make
    /// the conversation look live again.
    @Test("a frame after the ending does not bring the conversation back")
    func staysEndedThroughLastFrames() {
        let model = model()
        model.receive(.opened)
        model.receive(.ended(reason: "sleep"))

        model.receive(.turn(.listening))
        model.receive(.level(ConversationLevel(role: .assistant, rms: 0.5)))

        #expect(model.phase == .unavailable(.appStopped))
        #expect(model.turn == nil)
        #expect(model.level == nil)
    }

    /// Over the relay a new run of the same app opens no new feed, and the poll can
    /// miss the stop and the start. Once the app has had its time to exit, a frame is
    /// the new run's, and it makes the conversation live.
    @Test("an ending lapses once the app has had its time to exit")
    func endingLapsesAfterTheExitBudget() {
        var configuration = ConversationModel.Configuration()
        configuration.exitBudget = 0
        let model = model(configuration: configuration)
        model.receive(.opened)
        model.receive(.ended(reason: "sleep"))

        model.receive(.turn(.listening))

        #expect(model.turn == .listening)
        #expect(model.phase == .live)
    }

    /// The poll then sees the app gone. The record already says where it stops.
    @Test("the app stopping after its ending adds no second ending")
    func oneEndingOnly() {
        let model = model()
        model.receive(.opened)
        model.receive(.transcript(line("Goodnight", 1)))
        model.receive(.ended(reason: "sleep"))

        model.noteAppEnded()

        #expect(model.entries.filter {
            if case .ended = $0.kind {
                true
            } else {
                false
            }
        }.count == 1)
    }

    /// A new run of the app opens the feed again, and that is a conversation that works.
    @Test("a new opening after the ending lets the conversation go live")
    func reopensAfterEnding() {
        let model = model()
        model.receive(.opened)
        model.receive(.ended(reason: "sleep"))

        model.receive(.opened)

        #expect(model.phase == .live)
    }
}

/// Lets a seam reach the model it was given to, for a step that has to happen while
/// the seam runs.
@MainActor
private final class ModelReference {
    var model: ConversationModel?
}

/// How many times a seam ran.
@MainActor
private final class Count {
    var value = 0
}
