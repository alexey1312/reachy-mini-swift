@testable import ReachyKit
import Testing

/// The order a one-tap conversation takes, which no transport decides.
@Suite("Conversation launch")
struct ConversationLaunchTests {
    private let conversation = RobotApp.preview(name: ConversationLaunch.appName, installed: true)
    private let dance = RobotApp.preview(name: "reachy-mini-dance", installed: true)

    @Test("a conversation that holds the robot is attached to")
    func attaches() {
        let running = RobotAppStatus(app: conversation, state: .running)
        #expect(ConversationLaunch.plan(running: running, isInstalled: true) == .attach(conversation))
    }

    /// A conversation still starting holds the robot too, and a second start would be
    /// refused with "already running".
    @Test("a conversation still starting is attached to")
    func attachesWhileStarting() {
        let running = RobotAppStatus(app: conversation, state: .starting)
        #expect(ConversationLaunch.plan(running: running, isInstalled: nil) == .attach(conversation))
    }

    @Test("another app that holds the robot is refused, not stopped")
    func refusesAnotherApp() {
        let running = RobotAppStatus(app: dance, state: .running)
        #expect(ConversationLaunch.plan(running: running, isInstalled: true) == .refuse(busyWith: dance))
    }

    @Test("a completed app leaves the slot free", arguments: [true, false])
    func acceptsDone(installed: Bool) {
        let done = RobotAppStatus(app: dance, state: .done)
        #expect(ConversationLaunch.plan(running: done, isInstalled: installed) == (installed ? .start : .install))
    }

    @Test("Talk cannot open a conversation that is stopping")
    func refusesStoppingConversation() {
        let stopping = RobotAppStatus(app: conversation, state: .stopping)
        #expect(ConversationLaunch.plan(running: stopping, isInstalled: true) == .refuse(busyWith: conversation))
    }

    @Test("a crashed conversation is cleared too, not attached to")
    func clearsACrashedConversation() {
        let running = RobotAppStatus(app: conversation, state: .error)
        #expect(ConversationLaunch.plan(running: running, isInstalled: true) == .clearEndedApp)
    }

    @Test("a robot without the app installs it")
    func installs() {
        #expect(ConversationLaunch.plan(running: nil, isInstalled: false) == .install)
    }

    /// The relay before daemon 1.13 cannot list what is installed. The start's own
    /// refusal then says whether to install.
    @Test("a link that cannot list starts first", arguments: [Bool?.none, true])
    func startsWhenUnknownOrInstalled(installed: Bool?) {
        #expect(ConversationLaunch.plan(running: nil, isInstalled: installed) == .start)
    }

    /// A fork carries the same entry point, and the robot starts whichever it has.
    @Test("Pollen's own Space is the one installed")
    func prefersPollensSpace() {
        // The preview's Space id is `<author>/<name>`.
        let fork = RobotApp.preview(name: ConversationLaunch.appName, author: "someone")
        let pollen = RobotApp.preview(name: ConversationLaunch.appName, author: "pollen-robotics")
        #expect(ConversationLaunch.catalogueEntry(in: [fork, dance, pollen]) == pollen)
        #expect(ConversationLaunch.catalogueEntry(in: [fork, dance]) == fork)
        #expect(ConversationLaunch.catalogueEntry(in: [dance]) == nil)
    }
}
