import ReachyKit
@testable import ReachyMedia
import Testing

/// The permission answers later than the tap, and what was asked for in between must hold.
@MainActor
@Suite("Camera session microphone", .timeLimit(.minutes(1)))
struct CameraSessionMicrophoneTests {
    /// Holds each permission answer until the test gives it.
    @MainActor
    private final class Prompt {
        private(set) var waiting: [CheckedContinuation<PermissionState, Never>] = []
        private(set) var answered = 0

        func attach(to session: CameraSession) {
            session.requestMicPermission = { [self] in
                let answer = await withCheckedContinuation { waiting.append($0) }
                answered += 1
                return answer
            }
        }

        func wait(for count: Int) async {
            while waiting.count < count {
                await Task.yield()
            }
        }

        /// Returns after the session has read the answer.
        func answer(_ index: Int) async {
            let before = answered
            waiting[index].resume(returning: .granted)
            while answered == before {
                await Task.yield()
            }
            for _ in 0 ..< 10 {
                await Task.yield()
            }
        }
    }

    @Test("a granted permission opens the microphone")
    func opens() async {
        let session = CameraSession.preview(.streaming, micPermission: .granted)
        let prompt = Prompt()
        prompt.attach(to: session)

        session.setMicEnabled(true)
        await prompt.wait(for: 1)
        await prompt.answer(0)

        #expect(session.isMicEnabled)
    }

    @Test("a mute before the answer keeps the microphone off")
    func muteWins() async {
        let session = CameraSession.preview(.streaming, micPermission: .granted)
        let prompt = Prompt()
        prompt.attach(to: session)

        session.setMicEnabled(true)
        await prompt.wait(for: 1)
        session.setMicEnabled(false)
        await prompt.answer(0)

        #expect(!session.isMicEnabled)
    }

    @Test("the old answer does not open it, and the new one does")
    func lastRequestDecides() async {
        let session = CameraSession.preview(.streaming, micPermission: .granted)
        let prompt = Prompt()
        prompt.attach(to: session)

        session.setMicEnabled(true)
        await prompt.wait(for: 1)
        session.setMicEnabled(false)
        session.setMicEnabled(true)
        await prompt.wait(for: 2)

        await prompt.answer(0)
        #expect(!session.isMicEnabled)
        await prompt.answer(1)
        #expect(session.isMicEnabled)
    }
}
