import Foundation
import ReachyDesign
import ReachyKit

/// What is on the robot's NFC reader, and the two things a reader can do with it: link the
/// personality in use to it, and erase it (app 1.3.0).
///
/// ``ConversationModel`` owns the one instance, because the app announces a change in the
/// conversation's own feed. The chip and the settings section both read it from there.
@MainActor
@Observable
final class ConversationAccessoryModel {
    typealias Read = @MainActor (RobotSession, RobotApp) async throws -> ConversationAccessory
    typealias Link = @MainActor (RobotSession, RobotApp, String) async throws -> Void
    typealias Erase = @MainActor (RobotSession, RobotApp) async throws -> Void

    struct Seams {
        var read: Read = { try await $0.conversationAccessory(for: $1) }
        var link: Link = { try await $0.linkConversationAccessory(to: $2, for: $1) }
        var erase: Erase = { try await $0.eraseConversationAccessory(for: $1) }
    }

    /// Nil until the app answers, and after an app that has no NFC support.
    private(set) var current: ConversationAccessory?
    private(set) var isBusy = false
    /// Beside the controls, never in place of them. The next change clears it.
    private(set) var failure: String?

    /// Counts what the app announced, so a reading that was on its way can tell that it is
    /// the older of the two.
    private var announcements = 0
    private let seams: Seams

    init(seams: Seams = Seams()) {
        self.seams = seams
    }

    /// What the chip and the settings show. Nil hides both: most robots have no reader.
    var shown: ConversationAccessory? {
        current == .noReader ? nil : current
    }

    /// The app announced a change (`rfid.tag`).
    func receive(_ accessory: ConversationAccessory) {
        announcements += 1
        settle(on: accessory)
    }

    /// Reads the present state, because the app announces only a change.
    ///
    /// Silent, as the history is: nobody asked for it. An answer that was lost on the way is
    /// asked for again a few times, because a relay opens its feed only once.
    func load(app: RobotApp, session: RobotSession, retryInterval: Duration) async {
        for attempt in 1 ... ConversationModel.historyAttempts {
            do {
                try await read(app: app, session: session)
                return
            } catch {
                guard attempt < ConversationModel.historyAttempts, ConversationModel.isLostOnTheWay(error) else {
                    return
                }
                do {
                    try await Task.sleep(for: retryInterval)
                } catch {
                    return
                }
            }
        }
    }

    /// Whether Link has something to do: a tag is there, and it does not carry this
    /// personality already.
    func canLink(to personality: String?) -> Bool {
        guard let personality, let current else { return false }
        return current.isOnReader && current != .linked(personality)
    }

    /// Whether the tag carries something to erase.
    var canErase: Bool {
        switch current {
        case .linked, .unrecognized: true
        default: false
        }
    }

    func link(to personality: String, app: RobotApp, session: RobotSession) async {
        await run(app: app, session: session) { try await self.seams.link(session, app, personality) }
    }

    func erase(app: RobotApp, session: RobotSession) async {
        await run(app: app, session: session) { try await self.seams.erase(session, app) }
    }

    /// The copy lives here because a `confirmationDialog` captures as nothing in a
    /// reference image, and only a model test can read it.
    var eraseConfirmation: Confirmation {
        Confirmation(
            title: .reachy("Erase this accessory?"),
            message: .reachy("Reachy stops changing its personality for it. You can link it again."),
            confirm: .reachy("Erase")
        )
    }

    // MARK: -

    /// Reads the tag again after a failure too: a write that timed out here can have
    /// succeeded on the robot. Then the tag has changed, and ``settle(on:)`` takes the
    /// failure back.
    private func run(app: RobotApp, session: RobotSession, _ work: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        failure = nil
        do {
            try await work()
        } catch {
            failure.recordDaemonFailure(error)
        }
        isBusy = false
        try? await read(app: app, session: session)
    }

    /// `-32601` is an app with no NFC support, which is no failure.
    private func read(app: RobotApp, session: RobotSession) async throws {
        let asked = announcements
        do {
            let accessory = try await seams.read(session, app)
            guard asked == announcements, !Task.isCancelled else { return }
            settle(on: accessory)
        } catch ConversationFailure.methodNotFound {
            current = nil
        }
    }

    /// A refusal is about the tag that was there, so another tag clears it.
    private func settle(on accessory: ConversationAccessory) {
        guard accessory != current else { return }
        current = accessory
        failure = nil
    }
}

#if DEBUG
    extension ConversationAccessoryModel {
        /// A model already in its end state, for a preview.
        static func preview(
            _ accessory: ConversationAccessory?,
            isBusy: Bool = false,
            failure: String? = nil
        ) -> ConversationAccessoryModel {
            let model = ConversationAccessoryModel()
            model.current = accessory
            model.isBusy = isBusy
            model.failure = failure
            return model
        }
    }
#endif
