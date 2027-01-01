import ReachyKit

/// The skills screen with no screen: what it knows, and one function that changes it.
///
/// The calls overlap. A switch can move while the last one is still on its way, the
/// personality can change under a save, and an answer can come after the screen asked
/// something newer. So each call has a number, and there is one write at a time.
/// `TalkSkillsWalkTests` walks this function through each order of taps and answers.
///
/// **No secret comes here.** An install is a name; the request with the token goes past
/// this type, from the form to the call (`TalkSkillsModel.add`).
struct TalkSkills: Hashable {
    /// How a call ended when it did not do what was asked.
    enum Failure: Error, Hashable {
        /// The app answered no, so the robot is as it was.
        case refused(String)
        /// The source is not there, which for a removal is what was asked.
        case notInstalled
        /// No answer. The robot may have done it.
        case unanswered(String)
        /// An app before 1.0.
        case unsupported

        var message: String? {
            switch self {
            case let .refused(message), let .unanswered(message): message
            case .notInstalled, .unsupported: nil
            }
        }
    }

    enum Write: Hashable {
        case save(profile: String, changes: [String: Bool])
        case reset(profile: String)
        case install(name: String, wasInstalled: Bool)
        case remove(name: String)
    }

    /// A switch that moved and is not on its way to the robot yet.
    struct Choice: Hashable {
        let profile: String
        let tool: String
    }

    /// The tools a new source brought, which are off in every personality.
    struct Offer: Hashable {
        let source: String
        let profile: String
        let tools: [String]
    }

    struct Problem: Hashable {
        let message: String
        /// The personality whose change failed, which need not be the one on screen.
        var profile: String?
    }

    enum Event {
        case load
        case choose(profile: String)
        case toggle(tool: String, isOn: Bool)
        case reset
        case install(name: String)
        case remove(name: String)
        case acceptOffer
        case declineOffer
        // Answers.
        case accessRead(Int, Result<ConversationToolAccess, Failure>)
        case sourcesRead(Int, Result<ConversationToolSources, Failure>)
        case accessWritten(Int, Result<ConversationToolAccess, Failure>)
        case sourcesWritten(Int, Result<ConversationToolSources, Failure>)
        case serversAsked(Bool?)
    }

    enum Effect: Hashable {
        case readAccess(Int, profile: String?)
        case readSources(Int)
        case askServers
        case write(Int, Write)
    }

    struct Writing: Hashable {
        let id: Int
        let write: Write
    }

    /// The personality on screen. Nil until the app says which one is in use.
    private(set) var profile: String?
    private(set) var profiles: [ConversationToolAccess.Profile] = []
    /// What the robot last said about the personality on screen.
    private(set) var access: ConversationToolAccess?
    private(set) var sources: ConversationToolSources?
    /// Whether the app takes server addresses (1.3.1). Nil until it answers.
    private(set) var takesServers: Bool?
    private(set) var isUnsupported = false
    private(set) var writing: Writing?
    private(set) var waiting: [Choice: Bool] = [:]
    private(set) var offer: Offer?
    /// Why a change failed. The next change clears it.
    private(set) var problem: Problem?
    private(set) var accessFailure: String?
    private(set) var sourcesFailure: String?

    private(set) var accessReading: Int?
    private(set) var sourcesReading: Int?
    /// An install or a removal that got no answer, until the list says what came of it.
    private(set) var checking: Write?
    private var checkingMessage = ""
    /// The source to offer the tools of, when the next reading brings them.
    private var offering: String?
    private var lastID = 0

    init() {}

    // MARK: The one function that changes it

    /// A new life for another robot. The numbers go on, so a late answer finds no call.
    mutating func startOver() {
        let last = lastID
        self = TalkSkills()
        lastID = last
    }

    mutating func update(_ event: Event) -> [Effect] {
        switch event {
        case .load:
            return [readAccess(), readSources(), .askServers]
        case let .choose(profile):
            return choose(profile)
        case let .toggle(tool, isOn):
            return toggle(tool, isOn: isOn)
        case .reset:
            guard canReset, let profile else { return [] }
            return [start(.reset(profile: profile))]
        case let .install(name):
            return changeSources(.install(name: name, wasInstalled: sources?.contains(name) == true))
        case let .remove(name):
            return sources?.contains(name) == true ? changeSources(.remove(name: name)) : []
        case .acceptOffer:
            return acceptOffer()
        case .declineOffer:
            offer = nil
            return []
        default:
            return receive(event)
        }
    }

    private mutating func receive(_ answer: Event) -> [Effect] {
        switch answer {
        case let .accessRead(id, result):
            guard accessReading == id else { return [] }
            accessReading = nil
            accessArrived(result)
            return []
        case let .sourcesRead(id, result):
            guard sourcesReading == id else { return [] }
            sourcesReading = nil
            return sourcesArrived(result)
        case let .accessWritten(id, result):
            guard let write = finish(id) else { return [] }
            return accessWritten(result, by: write)
        case let .sourcesWritten(id, result):
            guard let write = finish(id) else { return [] }
            return sourcesWritten(result, by: write)
        case let .serversAsked(answer):
            takesServers = answer ?? takesServers
            return []
        default:
            return []
        }
    }

    private mutating func accessArrived(_ result: Result<ConversationToolAccess, Failure>) {
        switch result {
        case let .success(access): settle(access)
        case .failure(.unsupported): isUnsupported = true
        case let .failure(failure): accessFailure = failure.message
        }
    }

    // MARK: Switches

    private mutating func choose(_ profile: String) -> [Effect] {
        guard profile != self.profile else { return [] }
        self.profile = profile
        access = nil
        offer = nil
        problem = nil
        return [readAccess()]
    }

    private mutating func toggle(_ tool: String, isOn: Bool) -> [Effect] {
        guard canToggle, let access else { return [] }
        problem = nil
        let choice = Choice(profile: access.profile, tool: tool)
        // A switch that goes back to what the robot has, or will have, needs no call.
        waiting[choice] = isOn == sentOrSettled(tool, in: access) ? nil : isOn
        return saveWaiting()
    }

    private mutating func acceptOffer() -> [Effect] {
        guard canToggle, let offer else { return [] }
        self.offer = nil
        problem = nil
        for tool in offer.tools {
            waiting[Choice(profile: offer.profile, tool: tool)] = true
        }
        return saveWaiting()
    }

    /// Sends the waiting switches of one personality together, so that several quick taps
    /// restart the conversation once more and not once each.
    private mutating func saveWaiting() -> [Effect] {
        guard writing == nil, let profile = waiting.keys.map(\.profile).min() else { return [] }
        var changes: [String: Bool] = [:]
        for (choice, isOn) in waiting where choice.profile == profile {
            changes[choice.tool] = isOn
            waiting[choice] = nil
        }
        return [start(.save(profile: profile, changes: changes))]
    }

    private mutating func accessWritten(
        _ result: Result<ConversationToolAccess, Failure>,
        by write: Write
    ) -> [Effect] {
        var effects: [Effect] = []
        switch result {
        case let .success(access):
            if access.profile == profile {
                // A reading that started before this answer can be older than it.
                accessReading = nil
                settle(access)
            }
        case let .failure(failure):
            problem = Problem(message: failure.message ?? "", profile: write.profile)
            if write.profile == profile {
                effects.append(readAccess())
            }
        }
        return effects + saveWaiting()
    }

    private mutating func settle(_ access: ConversationToolAccess) {
        self.access = access
        profile = access.profile
        profiles = access.profiles
        accessFailure = nil
        guard let source = offering else { return }
        offering = nil
        let tools = access.available.filter { $0.kind == .source && $0.source == source }.map(\.id)
            .filter { !access.enabled.contains($0) }
        offer = tools.isEmpty || !access.isEditable
            ? nil
            : Offer(source: source, profile: access.profile, tools: tools)
    }

    // MARK: Sources

    private mutating func changeSources(_ write: Write) -> [Effect] {
        canChangeSources ? [start(write)] : []
    }

    private mutating func sourcesWritten(
        _ result: Result<ConversationToolSources, Failure>,
        by write: Write
    ) -> [Effect] {
        switch result {
        case let .success(sources):
            sourcesReading = nil
            return changed(to: sources, by: write)
        case .failure(.notInstalled) where write.isRemoval:
            offer = nil
            return [readSources(), readAccess()]
        case let .failure(.unanswered(message)):
            checking = write
            checkingMessage = message
            return [readSources()]
        case let .failure(failure) where write.isRemoval:
            // The app has no word of its own for a server that is gone already: it takes
            // the name for a Space and refuses it. The list is what tells the two apart.
            checking = write
            checkingMessage = failure.message ?? ""
            return [readSources()]
        case let .failure(failure):
            problem = Problem(message: failure.message ?? "")
            return []
        }
    }

    private mutating func sourcesArrived(_ result: Result<ConversationToolSources, Failure>) -> [Effect] {
        guard let write = checking else {
            switch result {
            case let .success(sources):
                self.sources = sources
                sourcesFailure = nil
            case let .failure(failure):
                sourcesFailure = failure.message
            }
            return []
        }
        checking = nil
        if case let .success(sources) = result {
            let isDone = switch write {
            // A source that was there before says nothing about the new reading of it.
            case let .install(name, wasInstalled): !wasInstalled && sources.contains(name)
            case let .remove(name): !sources.contains(name)
            case .save, .reset: false
            }
            if isDone {
                return changed(to: sources, by: write)
            }
            self.sources = sources
        }
        problem = Problem(message: checkingMessage)
        return []
    }

    private mutating func changed(to sources: ConversationToolSources, by write: Write) -> [Effect] {
        self.sources = sources
        sourcesFailure = nil
        offer = nil
        if case let .install(name, _) = write {
            offering = name
        }
        return [readAccess()]
    }

    // MARK: Calls

    private mutating func nextID() -> Int {
        lastID += 1
        return lastID
    }

    private mutating func readAccess() -> Effect {
        let id = nextID()
        accessReading = id
        accessFailure = nil
        return .readAccess(id, profile: profile)
    }

    private mutating func readSources() -> Effect {
        let id = nextID()
        sourcesReading = id
        return .readSources(id)
    }

    private mutating func start(_ write: Write) -> Effect {
        problem = nil
        let writing = Writing(id: nextID(), write: write)
        self.writing = writing
        return .write(writing.id, write)
    }

    private mutating func finish(_ id: Int) -> Write? {
        guard let writing, writing.id == id else { return nil }
        self.writing = nil
        return writing.write
    }
}
