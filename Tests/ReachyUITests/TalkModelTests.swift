import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// One tap from the Robot tab to a conversation: each path through the plan, and the
/// two it must never take.
@MainActor
@Suite("Talk model", .timeLimit(.minutes(1)))
struct TalkModelTests {
    private let conversation = RobotApp.preview(name: ConversationLaunch.appName, installed: true)
    private let dance = RobotApp.preview(name: "reachy-mini-dance", installed: true)

    /// Records what the model asked of the robot, in order.
    private final class Calls {
        var log: [String] = []
    }

    private func talk(_ model: TalkModel) async {
        let session = RobotSession.preview()
        await model.talk(session: session, attemptID: session.connectionAttemptID)
    }

    private func model(
        statuses: [RobotAppStatus?],
        installed: Bool? = true,
        install: TalkModel.InstallOutcome = .installed,
        startError: (any Error)? = nil,
        calls: Calls
    ) -> TalkModel {
        var startError = startError
        var statuses = statuses
        var seams = TalkModel.Seams()
        seams.readStatus = { _ in
            calls.log.append("status")
            return statuses.isEmpty ? nil : statuses.removeFirst()
        }
        seams.readInstalled = { _ in
            calls.log.append("installed")
            return installed
        }
        seams.readCatalogue = { [conversation] _ in
            calls.log.append("catalogue")
            return [conversation]
        }
        seams.heldRemotely = { _ in false }
        seams.stop = { _ in calls.log.append("stop") }
        seams.start = { [conversation] _, name in
            calls.log.append("start \(name)")
            if let error = startError {
                startError = nil
                throw error
            }
            return RobotAppStatus(app: conversation, state: .starting)
        }
        return TalkModel(seams: seams) { card in
            calls.log.append("install \(card.name)")
            return install
        }
    }

    @Test("an installed app is started and the screen opens")
    func startsAnInstalledApp() async {
        let calls = Calls()
        let model = model(statuses: [nil], calls: calls)

        await talk(model)

        #expect(calls.log == ["status", "installed", "start \(ConversationLaunch.appName)"])
        #expect(model.phase == .ready(conversation))
    }

    @Test("a missing app is installed, then started")
    func installsThenStarts() async {
        let calls = Calls()
        let model = model(statuses: [nil], installed: false, calls: calls)

        await talk(model)

        #expect(calls.log == [
            "status", "installed", "catalogue", "install \(ConversationLaunch.appName)",
            "start \(ConversationLaunch.appName)",
        ])
        #expect(model.phase == .ready(conversation))
    }

    @Test("a conversation already running is attached to, with nothing sent")
    func attaches() async {
        let calls = Calls()
        let model = model(statuses: [RobotAppStatus(app: conversation, state: .running)], calls: calls)

        await talk(model)

        #expect(calls.log == ["status"])
        #expect(model.phase == .ready(conversation))
    }

    /// Taking the robot from an app somebody started is not a tap's decision.
    @Test("another app is never stopped")
    func neverStopsAnotherApp() async {
        let calls = Calls()
        let model = model(statuses: [RobotAppStatus(app: dance, state: .running)], calls: calls)

        await talk(model)

        #expect(!calls.log.contains("stop"))
        #expect(model.phase == .busy(dance))
    }

    @Test("an app that ended is cleared, and the plan runs again")
    func clearsAnEndedApp() async {
        let calls = Calls()
        let model = model(statuses: [RobotAppStatus(app: dance, state: .error), nil], calls: calls)

        await talk(model)

        #expect(calls.log == ["status", "stop", "status", "installed", "start \(ConversationLaunch.appName)"])
        #expect(model.phase == .ready(conversation))
    }

    /// The daemon's one-way `stopping` wedge: another stop would answer the same.
    @Test("a slot that stays taken after one stop is reported, not stopped again")
    func stopsOnce() async {
        let calls = Calls()
        let ended = RobotAppStatus(app: dance, state: .error)
        let model = model(statuses: [ended, ended], calls: calls)

        await talk(model)

        #expect(calls.log.filter { $0 == "stop" }.count == 1)
        #expect(model.phase == .failed(ConversationLaunchFailure.slotStaysTaken.message))
    }

    @Test("a failed install is reported and nothing is started")
    func failedInstall() async {
        let calls = Calls()
        let model = model(statuses: [nil], installed: false, install: .failed("pip failed"), calls: calls)

        await talk(model)

        #expect(!calls.log.contains { $0.hasPrefix("start") })
        #expect(model.phase == .failed("pip failed"))
    }

    /// The relay before daemon 1.13 cannot list what is installed, so the start is
    /// tried first and its refusal says to install.
    @Test("a missing app on an older relay installs once", arguments: [
        "App 'reachy_mini_conversation_app' not installed",
        "No entry point found for app 'reachy_mini_conversation_app'",
    ])
    func installsAfterARefusedStart(message: String) async {
        let calls = Calls()
        let refusal = RemoteControlChannel.Failure.rpc(code: -32000, message: message, reason: nil)
        let model = model(statuses: [nil], installed: nil, startError: refusal, calls: calls)

        await talk(model)

        #expect(calls.log == [
            "status", "installed", "start \(ConversationLaunch.appName)", "catalogue",
            "install \(ConversationLaunch.appName)", "start \(ConversationLaunch.appName)",
        ])
        #expect(model.phase == .ready(conversation))
    }

    @Test("a connection change during installation cancels the start")
    func stopsAtReconnect() async {
        let session = RobotSession.preview()
        var seams = TalkModel.Seams()
        seams.readStatus = { _ in nil }
        seams.readInstalled = { _ in false }
        seams.readCatalogue = { [conversation] _ in [conversation] }
        seams.heldRemotely = { _ in false }
        seams.start = { [conversation] _, _ in
            Issue.record("Talk sent a start to the new connection.")
            return RobotAppStatus(app: conversation, state: .starting)
        }
        let model = TalkModel(seams: seams) { _ in
            session.disconnect()
            #expect(await session.connect(using: StoreRobotClient()))
            return .installed
        }
        await model.talk(session: session, attemptID: session.connectionAttemptID)
        #expect(model.phase == .idle)
    }

    @Test("Talk respects a remote operator on the LAN")
    func respectsRemoteLock() async {
        let client = StoreRobotClient()
        client.catalogueResponse = [conversation]
        client.lockStatus = RobotAppLockStatus(state: .remoteSession)
        let session = RobotSession.preview(client: client)
        let model = TalkModel { _ in
            Issue.record("Talk requested an install.")
            return .installed
        }
        await model.talk(session: session, attemptID: session.connectionAttemptID)
        #expect(model.phase == .failed(ConversationLaunchFailure.heldRemotely.message))
        #expect(client.started.isEmpty)
        #expect(client.motorWrites.isEmpty)
    }

    @Test("Talk checks the installed list after another client removes the app")
    func checksForExternalRemoval() async throws {
        let client = StoreRobotClient()
        client.catalogueResponse = [conversation]
        let session = RobotSession.preview(client: client)
        #expect(try await session.installedApps() == [conversation])
        let card = RobotApp.preview(name: ConversationLaunch.appName)
        client.catalogueResponse = [card]
        var installs: [RobotApp] = []
        var seams = TalkModel.Seams()
        seams.start = { [conversation] _, _ in RobotAppStatus(app: conversation, state: .starting) }
        let model = TalkModel(seams: seams) { app in
            installs.append(app)
            return .installed
        }
        await model.talk(session: session, attemptID: session.connectionAttemptID)
        #expect(installs == [card])
        #expect(model.phase == .ready(conversation))
    }

    @Test("a second tap while one runs does nothing")
    func oneRunAtATime() async {
        let calls = Calls()
        let model = model(statuses: [nil], calls: calls)
        model.phase = .installing

        await talk(model)

        #expect(calls.log.isEmpty)
    }

    @Test("every step has a sentence, and the end states that open a screen have none")
    func captions() {
        #expect(RobotTalkSection.caption(for: .idle) == nil)
        #expect(RobotTalkSection.caption(for: .ready(conversation)) == nil)
        #expect(RobotTalkSection.caption(for: .installing)?.contains("few minutes") == true)
        #expect(RobotTalkSection.caption(for: .busy(dance))?.contains(dance.title) == true)
        #expect(RobotTalkSection.caption(for: .failed("x")) == "x")
    }
}
