import Foundation
@testable import ReachyKit
import Testing

/// A Stop whose person leaves the robot before the play answers.
///
/// These are in the suite of the walk, because they share its robots and its stored settings.
extension AnotherRobotWalkTests {
    private func stopBeforeThePlayAnswers() async throws -> Run {
        let run = try await Run()
        for move in ["tap: dance", "kitchen takes: walk", "kitchen ends: walk", "tap: stop"] {
            await run.apply(move)
        }
        return run
    }

    @Test("a dance stopped before its play answers is stopped on the robot that the person left")
    func stopThenLeave() async throws {
        let run = try await stopBeforeThePlayAnswers()
        #expect(run.kitchen.state.waiting == [.play])

        await run.apply("change to the office robot")
        await run.apply("kitchen takes: play")

        #expect(run.kitchen.state.danced)
        #expect(run.kitchen.state.motions.isEmpty)
        #expect(run.office.state.commands.isEmpty)
        await run.finish()
    }

    @Test(
        "a stopped dance whose play got no answer is stopped on the robot that the person left",
        arguments: [URLError.Code.timedOut, .networkConnectionLost, .cancelled]
    )
    func stopThenTimeOut(code: URLError.Code) async throws {
        let run = try await stopBeforeThePlayAnswers()
        await run.apply("change to the office robot")

        run.kitchen.holdNextList()
        run.kitchen.timeOutPlay(code)
        await run.settle()
        run.kitchen.startLateDance()
        #expect(run.kitchen.state.motions == [.dance])
        await run.apply("kitchen takes: list")

        #expect(run.kitchen.state.motions.isEmpty)
        #expect(run.office.state.commands.isEmpty)
        await run.finish()
    }

    /// 127.0.0.9 answers nobody, so the gate stays on the failure.
    @Test("a connection that failed does not keep a stopped dance alive")
    func nextRobotIsAway() async throws {
        let run = try await stopBeforeThePlayAnswers()
        run.session.disconnect()
        #expect(await !run.session.connect(to: .init(host: "127.0.0.9")))
        #expect(run.session.phase != .idle)

        run.kitchen.holdNextList()
        run.kitchen.timeOutPlay()
        await run.settle()
        run.kitchen.startLateDance()
        await run.apply("kitchen takes: list")

        #expect(run.kitchen.state.motions.isEmpty)
        await run.finish()
    }

    @Test("a play that never reached the robot does not end the dance of another phone")
    func neverSent() async throws {
        let run = try await stopBeforeThePlayAnswers()
        await run.apply("change to the office robot")
        let phone = Task { _ = try? await run.kitchen.ask(.sleep) }
        await run.settle()
        await run.apply("kitchen takes: sleep")

        run.kitchen.timeOutPlay(.cannotConnectToHost)
        await run.settle()

        #expect(run.kitchen.state.motions == [.sleep])
        await run.finish()
        await phone.value
    }

    @Test("a handshake with the next robot does not keep a stopped dance alive")
    func nextRobotAnswersLate() async throws {
        let run = try await stopBeforeThePlayAnswers()
        run.session.disconnect()
        run.kitchen.holdNextList()
        run.kitchen.timeOutPlay()
        await run.settle()
        run.kitchen.startLateDance()
        run.office.holdHandshakes()
        let next = Task { await run.session.connect(to: .init(host: "127.0.0.2")) }
        await run.settle()
        #expect(run.session.phase == .connecting(.handshaking))
        await run.apply("kitchen takes: list")
        #expect(run.kitchen.state.motions == [.dance])

        run.office.answerHandshakes()
        #expect(await next.value)
        await run.settle()

        #expect(run.kitchen.state.motions.isEmpty)
        #expect(run.office.state.commands.isEmpty)
        await run.finish()
    }

    @Test("a Stop from before a disconnect does not end the sleep that came after it")
    func stopThenReturn() async throws {
        let run = try await stopBeforeThePlayAnswers()
        run.session.disconnect()
        #expect(await run.session.connect(to: .init(host: "127.0.0.1")))
        for move in ["tap: go to sleep", "kitchen takes: list", "kitchen takes: sleep"] {
            await run.apply(move)
        }
        #expect(run.kitchen.state.motions == [.sleep])

        // The robot sleeps, so it refuses the old play.
        await run.apply("kitchen takes: play")

        #expect(run.kitchen.state.motions == [.sleep])
        #expect(run.session.powerTransition == .goingToSleep)
        await run.finish()
    }

    @Test("a Stop does not end the sleep that another phone asked of the robot that was left")
    func anotherPhone() async throws {
        let run = try await stopBeforeThePlayAnswers()
        await run.apply("change to the office robot")
        let phone = Task { _ = try? await run.kitchen.ask(.sleep) }
        await run.settle()
        await run.apply("kitchen takes: sleep")

        await run.apply("kitchen takes: play")

        #expect(run.kitchen.state.motions == [.sleep])
        await run.finish()
        await phone.value
    }

    @Test("a slow list from before a new connection does not end the sleep that came after it")
    func returnDuringTheList() async throws {
        let run = try await stopBeforeThePlayAnswers()
        run.session.disconnect()
        run.kitchen.holdNextList()
        run.kitchen.timeOutPlay()
        await run.settle()
        #expect(run.kitchen.state.waiting == [.list])

        #expect(await run.session.connect(to: .init(host: "127.0.0.1")))
        let sleep = Task { await run.session.sleep() }
        await run.settle()
        await run.apply("kitchen takes: sleep")
        #expect(run.kitchen.state.motions == [.sleep])
        await run.apply("kitchen takes: list")

        #expect(run.kitchen.state.motions == [.sleep])
        await run.finish()
        sleep.cancel()
    }

    @Test("a dance with a known id is stopped with no list of the moves")
    func listFails() async throws {
        let run = try await stopBeforeThePlayAnswers()
        await run.apply("change to the office robot")
        run.kitchen.failLists()
        await run.apply("kitchen takes: play")

        #expect(run.kitchen.state.danced)
        #expect(run.kitchen.state.motions.isEmpty)
        #expect(run.kitchen.state.commands.contains("stop the sound"))
        await run.finish()
    }

    @Test("the music ends with the dance when the reply to the Stop is lost")
    func replyIsLost() async throws {
        let run = try await stopBeforeThePlayAnswers()
        await run.apply("change to the office robot")
        run.kitchen.loseStopReplies()
        #expect(!run.kitchen.state.commands.contains("stop the sound"))
        await run.apply("kitchen takes: play")

        #expect(run.kitchen.state.motions.isEmpty)
        #expect(run.kitchen.state.commands.contains("stop the sound"))
        await run.finish()
    }
}
