import Foundation
import ReachyKit

/// The personalities and voices the conversation app offers, and what happens when one
/// of them cannot be read.
///
/// **The two picker precedents in this app are split here on purpose, per axis.**
/// Failure takes `NetworkCredentialsFields`' shape — a line *beside* the control, with
/// whatever list is already on screen kept — because here the pickers are the entire
/// reason the sheet exists, and hiding them leaves a sheet with nothing in it and no
/// explanation. The *value* takes `AudioSettingsSection`'s unselectable tag, because
/// `voices.current` is a different call from `voices.list` and a voice set through the
/// app's own web page can legitimately not be in the list.
@MainActor
@Observable
final class ConversationVoiceModel {
    typealias ReadPersonalities = @MainActor (RobotSession, RobotApp) async throws -> ConversationPersonalities
    typealias ApplyPersonality = @MainActor (RobotSession, RobotApp, String, Bool) async throws -> Void
    typealias ReadVoices = @MainActor (RobotSession, RobotApp) async throws -> [String]
    typealias ReadCurrentVoice = @MainActor (RobotSession, RobotApp) async throws -> String?
    /// Answers the app's own sentence about the change.
    typealias ApplyVoice = @MainActor (RobotSession, RobotApp, String) async throws -> String?

    var personalities: ConversationPersonalities?
    var voices: [String] = []
    var currentVoice: String?
    /// Whether the enumerations have ever answered. Kept apart from "the list is empty",
    /// which is a real answer — the same distinction `canTuneProfile` draws.
    var hasLoaded = false
    var isBusy = false
    /// Beside the controls, never in place of them.
    var failure: String?
    /// Persist the personality for the next start as well as this one.
    var persists = false

    let readPersonalities: ReadPersonalities
    let applyPersonality: ApplyPersonality
    let readVoices: ReadVoices
    let readCurrentVoice: ReadCurrentVoice
    let applyVoiceCommand: ApplyVoice

    init(
        readPersonalities: @escaping ReadPersonalities = { try await $0.conversationPersonalities(for: $1) },
        applyPersonality: @escaping ApplyPersonality = {
            try await $0.applyConversationPersonality(named: $2, persist: $3, for: $1)
        },
        readVoices: @escaping ReadVoices = { try await $0.conversationVoices(for: $1) },
        readCurrentVoice: @escaping ReadCurrentVoice = { try await $0.currentConversationVoice(for: $1) },
        applyVoiceCommand: @escaping ApplyVoice = { try await $0.saveConversationVoice($2, for: $1).status }
    ) {
        self.readPersonalities = readPersonalities
        self.applyPersonality = applyPersonality
        self.readVoices = readVoices
        self.readCurrentVoice = readCurrentVoice
        self.applyVoiceCommand = applyVoiceCommand
    }

    /// Whether switching is refused by the app itself. A third flag rather than an empty
    /// list: a locked picker has to be *disabled and named*, because a control greyed out
    /// with no reason attached tells the reader nothing to act on.
    var isLocked: Bool {
        personalities?.isLocked == true
    }

    var lockedTo: String? {
        personalities?.lockedTo
    }

    /// A voice the robot is using that the list does not contain — set through the app's
    /// own settings page, most likely. A state to report, not a choice to offer.
    var hasUnlistedVoice: Bool {
        guard let currentVoice else { return false }
        return !voices.contains(currentVoice)
    }

    /// Safe to call from `.task` on every appearance: the guard is what makes a
    /// re-entered sheet cheap, and a refresh keeps whatever rows are already up.
    func load(app: RobotApp, session: RobotSession) async {
        guard !hasLoaded else { return }
        await refresh(app: app, session: session)
    }

    func refresh(app: RobotApp, session: RobotSession, onPersonalityChange: () async -> Void = {}) async {
        failure = nil
        do {
            let latest = try await readPersonalities(session, app)
            let currentChanged = personalities?.current != latest.current
            if personalities == nil || currentChanged || personalities?.startup != latest.startup {
                persists = latest.current == latest.startup
            }
            personalities = latest
            if hasLoaded, currentChanged {
                await onPersonalityChange()
            }
        } catch {
            failure.recordDaemonFailure(error)
        }
        do {
            voices = try await readVoices(session, app)
            currentVoice = try await readCurrentVoice(session, app)
        } catch {
            failure.recordDaemonFailure(error)
        }
        hasLoaded = true
    }

    /// Applies a personality.
    ///
    /// `force` is never sent. It makes the app apply a personality that is already the
    /// current one, which a reader who picks a row has no use for. It does not pass a
    /// lock: the app refuses a locked profile with `profile_locked` either way, and that
    /// refusal is reported.
    func apply(
        personality: String,
        app: RobotApp,
        session: RobotSession,
        onPersonalityChange: () async -> Void = {}
    ) async {
        // **Only re-read when it took.** A refresh clears the failure slot before it
        // starts, so refreshing after a refusal would wipe the very sentence the refusal
        // just wrote — a `profile_locked` that reported nothing at all.
        guard await run({ try await self.applyPersonality(session, app, personality, self.persists) }) else {
            return
        }
        await refresh(app: app, session: session, onPersonalityChange: onPersonalityChange)
    }

    /// Reads the voice back, because the app answers `ok` for a voice it could not set:
    /// the reason is only in its sentence ("Failed to change voice: …"). A reading that
    /// fails says nothing about the change, so the voice asked for stands.
    func apply(voice: String, app: RobotApp, session: RobotSession) async {
        var sentence: String?
        guard await run({ sentence = try await self.applyVoiceCommand(session, app, voice) }) else { return }
        let settled = await (try? readCurrentVoice(session, app)) ?? voice
        currentVoice = settled
        if settled != voice {
            failure = sentence
        }
    }

    /// Follows a personality that something else changed: an NFC hat, the app's own page,
    /// or another device.
    ///
    /// Also while this sheet writes something: the announcement comes once, so a change
    /// skipped then would never be read. The price is one more reading when the sheet's
    /// own change announces itself before the app has answered it.
    func follow(
        announced name: String?,
        app: RobotApp,
        session: RobotSession,
        onPersonalityChange: () async -> Void = {}
    ) async {
        guard let name, hasLoaded, name != personalities?.current else { return }
        await refresh(app: app, session: session, onPersonalityChange: onPersonalityChange)
    }

    /// - Returns: whether the work succeeded. Callers use it to decide whether to follow
    ///   up, never to decide what to report — that has already happened here.
    @discardableResult
    private func run(_ work: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        failure = nil
        do {
            try await work()
            return true
        } catch {
            failure.recordDaemonFailure(error)
            return false
        }
    }
}
