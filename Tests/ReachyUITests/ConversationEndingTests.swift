import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// Conversation app 1.2.0 says when it ends the conversation itself
/// (`conversation.phase`). The screen closes the conversation at once, and nothing
/// that was on its way then may open it again.
@MainActor
@Suite("Conversation ending", .timeLimit(.minutes(1)))
struct ConversationEndingTests {
    private static let app = RobotApp.preview(
        name: "reachy_mini_conversation_app",
        installed: true,
        customAppURL: "http://0.0.0.0:7860/"
    )

    private func session() -> RobotSession {
        .preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
    }

    private func model(
        configuration: ConversationModel.Configuration = ConversationModel.Configuration()
    ) -> ConversationModel {
        ConversationModel(
            configuration: configuration,
            events: { _, _ in AsyncStream { $0.finish() } },
            readStatus: { _, _ in ConversationBackendStatus(canProceed: true, isConnected: true) },
            readMicrophone: { _, _ in false },
            setMicrophone: { _, _, muted in muted },
            interruptConversation: { _, _ in },
            say: { _, _, _ in },
            readHistory: { _, _ in [] }
        )
    }

    private func line(_ text: String, _ sequence: Int, role: ConversationRole = .user) -> ConversationLine {
        ConversationLine(role: role, text: text, sequence: sequence)
    }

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

    /// The app ends the conversation while the screen's microphone read is on its way.
    /// The status read before it said connected, and that is no longer true.
    @Test("a microphone read on its way does not reopen an ended conversation")
    func endingOutranksAPendingMicrophoneRead() async {
        let reference = ConversationModelReference()
        let model = primingModel(
            readStatus: { _, _ in ConversationBackendStatus(canProceed: true, isConnected: true) },
            readMicrophone: { _, _ in
                reference.model?.receive(.ended(reason: "sleep"))
                return false
            }
        )
        reference.model = model

        await model.prime(app: Self.app, session: session())

        #expect(model.phase == .unavailable(.appStopped))
    }

    /// The same for the status read: a backend still starting when the app ended the
    /// conversation does not put the screen back to waiting for it.
    @Test("a status read on its way does not reopen an ended conversation")
    func endingOutranksAPendingStatusRead() async {
        let reference = ConversationModelReference()
        let reads = SeamCallCount()
        let model = primingModel(
            readStatus: { _, _ in
                reads.value += 1
                guard reads.value == 1 else { return ConversationBackendStatus(canProceed: true, isConnected: true) }
                reference.model?.receive(.ended(reason: "sleep"))
                return ConversationBackendStatus(canProceed: true, isConnected: false)
            },
            readMicrophone: { _, _ in false }
        )
        reference.model = model

        await model.prime(app: Self.app, session: session())

        #expect(model.phase == .unavailable(.appStopped))
    }

    private func primingModel(
        readStatus: @escaping ConversationModel.ReadStatus,
        readMicrophone: @escaping ConversationModel.ReadMicrophone
    ) -> ConversationModel {
        var configuration = ConversationModel.Configuration()
        configuration.retryInterval = .milliseconds(1)
        return ConversationModel(
            configuration: configuration,
            events: { _, _ in AsyncStream { $0.finish() } },
            readStatus: readStatus,
            readMicrophone: readMicrophone,
            setMicrophone: { _, _, muted in muted },
            interruptConversation: { _, _ in },
            say: { _, _, _ in },
            readHistory: { _, _ in [] }
        )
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
