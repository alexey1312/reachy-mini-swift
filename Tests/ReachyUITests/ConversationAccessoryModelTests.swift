import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// What the conversation makes of the robot's NFC reader (app 1.3.0).
@MainActor
@Suite("Conversation accessory", .timeLimit(.minutes(1)))
struct ConversationAccessoryModelTests {
    private static let app = RobotApp.preview(name: "reachy_mini_conversation_app", installed: true)

    /// The robot's side of the calls.
    private final class Robot {
        var accessory: ConversationAccessory = .blank
        var readings = 0
        var linked: [String] = []
        var erased = 0
    }

    private func session() -> RobotSession {
        .preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
    }

    private func seams(_ robot: Robot) -> ConversationAccessoryModel.Seams {
        ConversationAccessoryModel.Seams(
            read: { _, _ in
                robot.readings += 1
                return robot.accessory
            },
            link: { _, _, personality in
                robot.linked.append(personality)
                robot.accessory = .linked(personality)
            },
            erase: { _, _ in
                robot.erased += 1
                robot.accessory = .blank
            }
        )
    }

    private func load(_ model: ConversationAccessoryModel) async {
        await model.load(app: Self.app, session: session(), retryInterval: .milliseconds(1))
    }

    // MARK: Reading

    @Test("an app with no NFC support shows nothing and is asked once")
    func olderApp() async {
        var readings = 0
        var seams = ConversationAccessoryModel.Seams()
        seams.read = { _, _ in
            readings += 1
            throw ConversationFailure.methodNotFound
        }
        let model = ConversationAccessoryModel(seams: seams)

        await load(model)

        #expect(model.shown == nil)
        #expect(model.failure == nil)
        #expect(readings == 1)
    }

    @Test("a robot with no reader shows nothing, and an empty reader shows itself")
    func readerOrNot() async {
        let robot = Robot()
        let model = ConversationAccessoryModel(seams: seams(robot))

        robot.accessory = .noReader
        await load(model)
        #expect(model.shown == nil)

        robot.accessory = .empty
        await load(model)
        #expect(model.shown == .empty)
    }

    /// A relay opens its feed once, possibly before the app serves its own socket.
    @Test("an answer lost on the way is asked for again")
    func retries() async {
        var readings = 0
        var seams = ConversationAccessoryModel.Seams()
        seams.read = { _, _ in
            readings += 1
            guard readings > 2 else { throw ConversationFailure.timedOut }
            return .blank
        }
        let model = ConversationAccessoryModel(seams: seams)

        await load(model)

        #expect(model.current == .blank)
        #expect(readings == 3)
    }

    /// The hat came off while the first reading was on its way back.
    @Test("an announcement outranks a reading that was already on its way")
    func announcementWins() async {
        var model: ConversationAccessoryModel?
        var seams = ConversationAccessoryModel.Seams()
        seams.read = { _, _ in
            model?.receive(.empty)
            return .linked("chef_bot_appetit")
        }
        model = ConversationAccessoryModel(seams: seams)

        if let model {
            await load(model)
        }

        #expect(model?.current == .empty)
    }

    // MARK: The conversation's feed

    @Test("the conversation reads the reader when it starts, and follows what the app announces")
    func followsTheFeed() async {
        let robot = Robot()
        robot.accessory = .linked("captain_circuit")
        let (stream, continuation) = AsyncStream.makeStream(of: ConversationEvent.self)
        let model = ConversationModel(
            events: { _, _ in stream },
            readHistory: { _, _ in [] },
            accessories: ConversationAccessoryModel(seams: seams(robot))
        )
        let observer = Task { await model.observe(app: Self.app, session: session()) }
        defer { observer.cancel() }

        // No frame has arrived yet: a hat that was on before is not announced.
        await waitUntil("the hat is read") { model.accessories.current == .linked("captain_circuit") }

        continuation.yield(.accessory(.empty))
        await waitUntil("the hat is off") { model.accessories.current == .empty }
        continuation.finish()
    }

    // MARK: Link and erase

    @Test("link is offered for a tag that does not carry this personality", arguments: [
        (ConversationAccessory.blank, true),
        (.unrecognized, true),
        (.linked("queen_antennette"), true),
        (.linked("chef_bot_appetit"), false),
        (.empty, false),
        (.noReader, false),
        (.unknown("charging"), false),
    ])
    func offersLink(accessory: ConversationAccessory, offered: Bool) {
        let model = ConversationAccessoryModel.preview(accessory)
        #expect(model.canLink(to: "chef_bot_appetit") == offered)
        #expect(!model.canLink(to: nil))
    }

    @Test("erase is offered for a tag that carries something", arguments: [
        (ConversationAccessory.linked("chef_bot_appetit"), true),
        (.unrecognized, true),
        (.blank, false),
        (.empty, false),
    ])
    func offersErase(accessory: ConversationAccessory, offered: Bool) {
        #expect(ConversationAccessoryModel.preview(accessory).canErase == offered)
    }

    @Test("a link sends the identifier, and shows what the robot reads afterwards")
    func links() async {
        let robot = Robot()
        let model = ConversationAccessoryModel(seams: seams(robot))
        await load(model)

        await model.link(to: "user_personalities/guide", app: Self.app, session: session())

        #expect(robot.linked == ["user_personalities/guide"])
        #expect(model.current == .linked("user_personalities/guide"))
        #expect(model.failure == nil)
        #expect(!model.isBusy)
    }

    @Test("an erase leaves a blank tag")
    func erases() async {
        let robot = Robot()
        robot.accessory = .linked("chef_bot_appetit")
        let model = ConversationAccessoryModel(seams: seams(robot))
        await load(model)

        await model.erase(app: Self.app, session: session())

        #expect(robot.erased == 1)
        #expect(model.current == .blank)
    }

    @Test("a refusal is shown in the robot's words until another tag is there")
    func reportsARefusal() async {
        let robot = Robot()
        var seams = seams(robot)
        seams.link = { _, _, _ in
            throw ConversationFailure.rejected(
                code: -32000,
                reason: .unknown("write_failed"),
                message: "Tag is locked."
            )
        }
        let model = ConversationAccessoryModel(seams: seams)
        await load(model)

        await model.link(to: "default", app: Self.app, session: session())
        #expect(model.failure == "Tag is locked.")
        #expect(model.current == .blank)

        model.receive(.blank)
        #expect(model.failure == "Tag is locked.")
        model.receive(.empty)
        #expect(model.failure == nil)
    }

    /// The robot can finish a write after this client gave up on it.
    @Test("a link that timed out here and reached the tag is no failure")
    func readsAfterATimeout() async {
        let robot = Robot()
        var seams = seams(robot)
        seams.link = { _, _, personality in
            robot.accessory = .linked(personality)
            throw ConversationFailure.timedOut
        }
        let model = ConversationAccessoryModel(seams: seams)
        await load(model)

        await model.link(to: "default", app: Self.app, session: session())

        #expect(model.current == .linked("default"))
        #expect(model.failure == nil)
    }

    // MARK: Words

    @Test("a linked hat is named as the personality picker names it")
    func names() {
        #expect(ConversationAccessoryCaption.title(for: .linked("chef_bot_appetit")) == "Chef Bot Appetit")
        #expect(ConversationAccessoryCaption.title(for: .unknown("charging")) == "charging")
    }

    /// The chip stands alone. The settings row stands under the "Accessory" heading.
    @Test("the chip names the thing, and the settings row only its state")
    func shortAndLongWords() {
        #expect(ConversationAccessoryCaption.title(for: .blank) == "Blank accessory")
        #expect(ConversationAccessoryCaption.state(of: .blank) == "Blank")
        #expect(ConversationAccessoryCaption.title(for: .unrecognized) == "Unrecognized accessory")
        #expect(ConversationAccessoryCaption.state(of: .unrecognized) == "Unrecognized")
        #expect(ConversationAccessoryCaption.state(of: .empty) == "Nothing")
    }

    @Test("a hat whose personality is not in use does not claim that it is")
    func anotherPersonalityInUse() throws {
        let hat = ConversationAccessory.linked("mars_rover")
        let same = try #require(ConversationAccessoryCaption.explanation(for: hat, inUse: "mars_rover"))
        let other = try #require(ConversationAccessoryCaption.explanation(for: hat, inUse: "noir_detective"))
        let unread = try #require(ConversationAccessoryCaption.explanation(for: hat, inUse: nil))

        #expect(same.contains("uses this personality"))
        #expect(other.contains("uses another personality"))
        #expect(unread == same)
    }

    /// The dialog captures as nothing, so this is the one place its words are read.
    @Test("the erase dialog says that the link can be made again")
    func eraseCopy() {
        let confirmation = ConversationAccessoryModel.preview(.unrecognized).eraseConfirmation
        #expect(String(localized: confirmation.title) == "Erase this accessory?")
        #expect(String(localized: confirmation.message).contains("link it again"))
        #expect(String(localized: confirmation.confirm) == "Erase")
    }
}
