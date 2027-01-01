import Foundation
import ReachyIntrospection
@testable import ReachyKit
@testable import ReachyUI
import Testing

@MainActor
@Suite("Talk skills model")
struct TalkSkillsModelTests {
    /// Made for this test. No server knows it.
    private static let secret = "test-only-77b0d2"
    private static let app = RobotApp.preview(name: "reachy_mini_conversation_app", installed: true)

    private func session() -> RobotSession {
        let session = RobotSession.preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
        session.openEncryptedConversation = { _ in nil }
        return session
    }

    private func seams() -> TalkSkillsModel.Seams {
        var seams = TalkSkillsModel.Seams()
        seams.readAccess = { _, _, _ in .preview }
        seams.readSources = { _, _ in .preview }
        seams.askServers = { _, _ in true }
        return seams
    }

    private func form() -> AddSkillModel {
        let form = AddSkillModel()
        form.address = "https://example.com/mcp"
        form.alias = "lab"
        form.token = Self.secret
        return form
    }

    @Test("a failed save puts the switch back and says why")
    func failedSave() async {
        var seams = seams()
        seams.change = { _, _, _, _ in
            throw ConversationFailure.rejected(code: -32000, reason: .profileLocked, message: "locked")
        }
        let model = TalkSkillsModel(seams: seams)
        let session = session()
        await model.load(app: Self.app, session: session)
        #expect(model.state.isOn("dance"))

        await model.send(.toggle(tool: "dance", isOn: false), app: Self.app, session: session)

        #expect(model.state.isOn("dance"))
        #expect(model.state.problem?
            .message == String(localized: .reachy("The conversation app has locked its skills.")))
    }

    @Test("an app with no such method asks for an update")
    func oldApp() async {
        var seams = seams()
        seams.readAccess = { _, _, _ in throw ConversationFailure.methodNotFound }
        let model = TalkSkillsModel(seams: seams)
        await model.load(app: Self.app, session: session())
        #expect(model.state.isUnsupported)
    }

    @Test("an install offers the new skills, and the form forgets the token")
    func addsAndOffers() async {
        var seams = seams()
        var received: ConversationToolSourceRequest?
        seams.add = { _, _, request, _ in
            received = request
            return ConversationToolSources(sources: [.init(name: "lab", toolCount: 1)])
        }
        seams.readAccess = { _, _, _ in
            ConversationToolAccess(
                profile: "default",
                available: [ConversationTool(id: "lab__lamp", kind: .source, source: "lab")]
            )
        }
        let model = TalkSkillsModel(seams: seams)
        let session = session()
        await model.load(app: Self.app, session: session)
        let form = form()

        #expect(await form.add(to: model, app: Self.app, session: session))

        #expect(received?.holdsSecret == true)
        #expect(form.token.isEmpty)
        #expect(model.state.offer?.tools == ["lab__lamp"])
        #expect(!model.state.isOn("lab__lamp"))
    }

    @Test("a refused install keeps the address and forgets the token")
    func refusedInstall() async {
        var seams = seams()
        seams.add = { _, _, _, _ in
            throw ConversationFailure.rejected(code: nil, reason: .toolSourceInstallFailed, message: "HTTP 401")
        }
        let model = TalkSkillsModel(seams: seams)
        let session = session()
        await model.load(app: Self.app, session: session)
        let form = form()

        #expect(await !form.add(to: model, app: Self.app, session: session))
        #expect(form.failure?.contains("HTTP 401") == true)
        #expect(form.token.isEmpty && !form.address.isEmpty)
    }

    @Test("a lost answer is no failure when the list has the new source")
    func lostAnswer() async {
        var seams = seams()
        var hasLab = false
        seams.add = { _, _, _, _ in
            hasLab = true
            throw ConversationFailure.timedOut
        }
        seams.readSources = { _, _ in
            ConversationToolSources(sources: hasLab ? [.init(name: "lab", toolCount: 1)] : [])
        }
        let model = TalkSkillsModel(seams: seams)
        let session = session()
        await model.load(app: Self.app, session: session)
        #expect(await form().add(to: model, app: Self.app, session: session))
    }

    @Test("a refused removal is a failure only while the list has the source", arguments: [true, false])
    func refusedRemoval(isStillThere: Bool) async {
        let lab = ConversationToolSources(sources: [.init(name: "lab", toolCount: 1)])
        var seams = seams()
        var listed = lab
        seams.readSources = { _, _ in listed }
        // The words of the app for a server that another device removed.
        seams.remove = { _, _, _ in
            throw ConversationFailure.rejected(code: nil, reason: nil, message: "Invalid Space slug 'lab'")
        }
        let model = TalkSkillsModel(seams: seams)
        let session = session()
        await model.load(app: Self.app, session: session)
        listed = isStillThere ? lab : ConversationToolSources(sources: [])

        await model.send(.remove(name: "lab"), app: Self.app, session: session)

        #expect(model.state.sources == listed)
        #expect((model.state.problem != nil) == isStillThere)
    }

    @Test("with no encrypted link the form asks, and keeps the token for the answer")
    func asksForPlainLink() async {
        var seams = seams()
        var allowed: [Bool] = []
        seams.add = { _, _, _, allowsPlainLink in
            allowed.append(allowsPlainLink)
            guard allowsPlainLink else { throw ConversationToolError.noEncryptedLink }
            return .preview
        }
        let model = TalkSkillsModel(seams: seams)
        let session = session()
        await model.load(app: Self.app, session: session)
        let form = form()

        #expect(await !form.add(to: model, app: Self.app, session: session))
        #expect(form.needsPlainLink && form.token == Self.secret)
        #expect(!form.canAdd(over: .encryptedOnDemand))
        form.agreesToPlainLink = true
        #expect(await form.add(to: model, app: Self.app, session: session))
        #expect(allowed == [false, true])
        #expect(form.token.isEmpty && !form.agreesToPlainLink)
    }

    // MARK: The form

    @Test("plain HTTP with a token needs an answer, for this address only")
    func plainHTTP() {
        let form = form()
        #expect(form.canAdd(over: .encrypted))
        form.fillInHomeAssistant()
        #expect(form.asksAboutPlainHTTP && !form.canAdd(over: .encrypted))
        form.agreesToPlainHTTP = true
        #expect(form.canAdd(over: .encrypted))
        #expect(!form.canAdd(over: .plain))
        form.address = "http://192.168.1.5/mcp"
        #expect(!form.agreesToPlainHTTP)
        form.token = ""
        #expect(form.canAdd(over: .plain))
    }

    @Test("a password in the address never leaves the form")
    func refusesCredentials() {
        let form = form()
        form.address = "https://me:pw@example.com/mcp"
        form.hasLeftField = true
        #expect(form.request == nil)
        #expect(form.mistake != nil)
    }

    @Test("no state, dump or introspection tree has the token")
    func tokenIsNowhere() async {
        let session = session()
        var seams = seams()
        var during = ""
        let form = form()
        let registry = IntrospectionRegistry()
        let tree = AppIntrospection.tree(
            session: session, router: ReachyRouter(), progress: ConnectProgressModel(dwell: .zero), registry: registry
        )
        let box = Box()
        seams.add = { _, _, request, _ in
            // While the call runs, which is the only time the request is alive.
            dump(box.model?.state, to: &during)
            dump(request, to: &during)
            dump(form, to: &during)
            during += String(reflecting: form) + "\(tree.snapshot())"
            return .preview
        }
        let busy = TalkSkillsModel(seams: seams)
        box.model = busy
        await busy.load(app: Self.app, session: session)
        _ = await form.add(to: busy, app: Self.app, session: session)

        #expect(during.contains("lab"))
        #expect(!during.contains(Self.secret))
        var after = ""
        dump(busy.state, to: &after)
        #expect(!after.contains(Self.secret))
        for value in UserDefaults.standard.dictionaryRepresentation().values {
            #expect(!"\(value)".contains(Self.secret))
        }
    }

    private final class Box {
        var model: TalkSkillsModel?
    }

    // MARK: Words

    @Test("the question before a removal names the token only for a server")
    func removalQuestion() {
        let server = SkillConfirmation.remove(.init(name: "hass"))
        let space = SkillConfirmation.remove(.init(name: "example/search-tool"))
        #expect(server.message.key.contains("token"))
        #expect(!space.message.key.contains("token"))
    }

    @Test("a tool reads as words, and a file of the owner keeps its own text")
    func captions() {
        #expect(SkillCaption.prettified("get_live_context") == "Get live context")
        #expect(SkillCaption.prettified("HassTurnOn") == "Hass turn on")
        let own = ConversationTool(id: "camera", kind: .external, source: "External", summary: "Mine")
        #expect(SkillCaption.words(for: own).detail == "Mine")
        #expect(SkillCaption.words(for: ConversationTool(id: "dance")).detail == nil)
        let light = ConversationTool(id: "home__HassTurnOn", kind: .source, source: "home")
        #expect(SkillCaption.words(for: light).title == "Turn on")
        #expect(SkillCaption.title(ofMissing: "old_space__get_time") == "Get time")
    }

    @Test("groups put search and weather first")
    func groups() {
        #expect(SkillGroup.groups(of: .preview).map(\.place) == [.online, .source("hass"), .builtIn])
    }
}
