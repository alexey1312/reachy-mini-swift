import Foundation
import ReachyKit

/// One tap from the Robot tab to a conversation (`ConversationLaunch`).
///
/// It installs the conversation app if the robot does not have it, clears an app that
/// ended, starts the conversation app, and then hands over to `ConversationScreen`,
/// which waits for the voice backend itself. It never takes the robot from another app.
@MainActor
@Observable
final class TalkModel {
    enum Phase: Equatable {
        case idle
        case checking
        case clearing
        case installing
        case starting
        /// The conversation app holds the robot, and the screen can open on it.
        case ready(RobotApp)
        case busy(RobotApp)
        case failed(String)
    }

    typealias ReadStatus = @MainActor (RobotSession) async throws -> RobotAppStatus?
    typealias ReadInstalled = @MainActor (RobotSession) async throws -> Bool?
    typealias ReadCatalogue = @MainActor (RobotSession) async throws -> [RobotApp]
    /// Installs the card, and answers whether the robot has the app afterwards.
    typealias Install = @MainActor (RobotApp) async -> InstallOutcome
    typealias Stop = @MainActor (RobotSession) async throws -> Void
    typealias Start = @MainActor (RobotSession, String) async throws -> RobotAppStatus

    enum InstallOutcome: Equatable {
        case installed
        /// The relay before daemon 1.13 gave no answer in time. Asking again is free,
        /// so the start is tried: it says whether the app is there.
        case unconfirmed
        case failed(String)
    }

    struct Seams {
        var readStatus: ReadStatus = { try await $0.currentApp() }
        var readInstalled: ReadInstalled = { session in
            // The relay before daemon 1.13 cannot list what is installed.
            guard !session.isRemote || session.hasRelayAppStore else { return nil }
            return try await session.installedApps(refresh: true).contains(where: \.exposesConversationRPC)
        }

        var readCatalogue: ReadCatalogue = { try await $0.appCatalogue() }
        var stop: Stop = { try await $0.stopCurrentApp() }
        var heldRemotely: @MainActor (RobotSession) async throws -> Bool = { session in
            guard !session.isRemote else { return false }
            return try await session.appLockStatus().state == .remoteSession
        }

        var start: Start = { try await $0.startApp(named: $1, preservingRemoteSession: true) }
    }

    var phase: Phase = .idle

    let seams: Seams
    let install: Install

    init(seams: Seams = Seams(), install: @escaping Install) {
        self.seams = seams
        self.install = install
    }

    var isWorking: Bool {
        switch phase {
        case .checking, .clearing, .installing, .starting: true
        case .idle, .ready, .busy, .failed: false
        }
    }

    /// Runs the plan to its end. One run at a time: a second tap while one runs does
    /// nothing.
    func talk(session: RobotSession, attemptID: UUID) async {
        guard !isWorking, attemptID == session.connectionAttemptID else { return }
        phase = .checking
        do {
            try await advance(session: session, attemptID: attemptID, clearedOnce: false)
        } catch {
            if session.connectionAttemptID == attemptID {
                fail(error)
            } else {
                phase = .idle
            }
        }
    }

    /// The screen was opened, or the reader left it. The next tap plans again.
    func reset() {
        guard !isWorking else { return }
        phase = .idle
    }

    private func advance(session: RobotSession, attemptID: UUID, clearedOnce: Bool) async throws {
        let running = try await seams.readStatus(session)
        try session.checkConnection(attemptID)
        let needsInstalled = running == nil || running?.state == .done
        let installed = needsInstalled ? try await seams.readInstalled(session) : nil
        try session.checkConnection(attemptID)
        switch ConversationLaunch.plan(running: running, isInstalled: installed) {
        case let .attach(app):
            phase = .ready(app)
        case let .refuse(busyWith: app):
            phase = .busy(app)
        case .clearEndedApp:
            // Once only: a slot that stays taken after a stop is the daemon's wedge,
            // and another stop would answer the same.
            guard !clearedOnce else { throw ConversationLaunchFailure.slotStaysTaken }
            phase = .clearing
            try await seams.stop(session)
            try session.checkConnection(attemptID)
            try await advance(session: session, attemptID: attemptID, clearedOnce: true)
        case .install:
            try await installThenStart(session: session, attemptID: attemptID)
        case .start:
            try await start(session: session, attemptID: attemptID, installIfMissing: installed == nil)
        }
    }

    private func installThenStart(session: RobotSession, attemptID: UUID) async throws {
        phase = .installing
        guard let card = try await ConversationLaunch.catalogueEntry(in: seams.readCatalogue(session)) else {
            throw ConversationLaunchFailure.notInCatalogue
        }
        try session.checkConnection(attemptID)
        let outcome = await install(card)
        try session.checkConnection(attemptID)
        switch outcome {
        case .installed, .unconfirmed:
            try await start(session: session, attemptID: attemptID, installIfMissing: false)
        case let .failed(message):
            phase = .failed(message)
        }
    }

    private func start(session: RobotSession, attemptID: UUID, installIfMissing: Bool) async throws {
        if try await seams.heldRemotely(session) {
            throw ConversationLaunchFailure.heldRemotely
        }
        try session.checkConnection(attemptID)
        phase = .starting
        do {
            let status = try await seams.start(session, ConversationLaunch.appName)
            try session.checkConnection(attemptID)
            phase = .ready(status.app)
        } catch let error where installIfMissing && Self.meansNotInstalled(error) {
            try session.checkConnection(attemptID)
            try await installThenStart(session: session, attemptID: attemptID)
        }
    }

    private static func meansNotInstalled(_ error: any Error) -> Bool {
        switch error as? RemoteControlChannel.Failure {
        case let .robot(message), let .rpc(_, message, _):
            ConversationLaunch.startRefusalMeansNotInstalled(message)
        default:
            false
        }
    }

    private func fail(_ error: any Error) {
        if let failure = error as? ConversationLaunchFailure {
            phase = .failed(failure.message)
            return
        }
        guard let message = RobotSession.message(for: error) else {
            phase = .idle
            return
        }
        phase = .failed(message)
    }
}

/// The reasons that Talk cannot continue.
enum ConversationLaunchFailure: Error, Equatable {
    /// The app slot still holds an app that ended, after a stop.
    case slotStaysTaken
    /// The catalogue has no conversation app to install.
    case notInCatalogue
    /// A remote session holds the robot, and a start over the LAN would take it.
    case heldRemotely

    var message: String {
        switch self {
        case .heldRemotely:
            String(localized: .reachy("Someone is driving this robot over Hugging Face right now."))
        case .slotStaysTaken:
            String(localized: .reachy("An app that stopped still holds the robot. Restart the robot's software."))
        case .notInCatalogue:
            String(localized: .reachy("The robot's app catalogue has no conversation app to install."))
        }
    }
}

extension TalkModel {
    /// The install through the shell's `AppInstallModel`, so the Apps tab sees the same
    /// job and its log.
    static func install(with model: AppInstallModel, store: AppStoreModel) -> Install {
        { card in
            let attemptID = store.session.connectionAttemptID
            guard let result = await model.perform(.install(card)) else {
                return .failed(String(localized: AppInstallModel.busyCaption))
            }
            switch result {
            case .succeeded:
                if store.session.connectionAttemptID == attemptID, store.session.canInstallFromCatalogue {
                    await store.reloadInstalled(session: store.session, after: result)
                }
                return .installed
            case .unconfirmed: return .unconfirmed
            case let .failed(_, message): return .failed(message)
            case .daemonRestarted: return .installed
            case .idle, .running: return .failed(String(localized: .reachy("The install did not finish.")))
            }
        }
    }
}

#if DEBUG
    extension TalkModel {
        /// A model already in its end state, for a preview.
        static func preview(_ phase: Phase = .idle) -> TalkModel {
            let model = TalkModel(install: { _ in .installed })
            model.phase = phase
            return model
        }
    }
#endif
