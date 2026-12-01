import Foundation
import Observation
import ReachyDesign
import ReachyKit

/// Drives one install, update or removal from the moment the daemon accepts the
/// job to the moment there is something honest to tell the user.
///
/// The daemon answers all three with a job id straight away and reports the work
/// out of band, so nothing here can be learned from an HTTP status: a job that
/// fails still returns 200, and a job whose daemon restarted stops existing
/// altogether. `AppJobMonitor` reconciles the socket and the poll; this turns its
/// four outcomes into four things a screen can say.
@MainActor
@Observable
final class AppInstallModel {
    enum Operation: Equatable {
        case install(RobotApp)
        case update(RobotApp)
        case remove(RobotApp)

        var app: RobotApp {
            switch self {
            case let .install(app), let .update(app), let .remove(app): app
            }
        }

        /// One whole sentence per case (a sentence is one key): a translator
        /// cannot reorder an English fragment interpolated into a format string.
        var progressCaption: LocalizedStringResource {
            switch self {
            case let .install(app): .reachy("Installing \(app.title)…")
            case let .update(app): .reachy("Updating \(app.title)…")
            case let .remove(app): .reachy("Removing \(app.title)…")
            }
        }

        var notificationKind: JobNotificationPlan.Kind {
            switch self {
            case .install: .appInstall
            case .update: .appUpdate
            case .remove: .appRemove
            }
        }

        /// Upstream's budgets, which are what the robot was tested against.
        var configuration: AppJobMonitor.Configuration {
            switch self {
            case .install: .install
            case .update: .update
            case .remove: .removal
            }
        }
    }

    enum State: Equatable {
        case idle
        case running(Operation)
        case succeeded(Operation)
        case failed(Operation, String)
        /// The daemon restarted mid-job and took its job register with it. The work
        /// may well have finished — the installed list is the only way to know.
        case daemonRestarted(Operation)
        /// The robot said nothing within the budget, over the relay. Not a failure:
        /// the install carries on there whether anybody waits or not, and asking
        /// again costs nothing once it has finished. The LAN keeps `.failed` for the
        /// same silence, because there the installed list is one tap away.
        case unconfirmed(Operation)
    }

    private(set) var state: State = .idle
    /// Shared with `LogConsoleView`, so `uv pip install` output gets the same
    /// filter, pause and export the daemon journal has.
    let log = LogConsoleModel()

    private let session: RobotSession
    /// The one step a stubbed client cannot drive: it opens a WebSocket and polls
    /// alongside it. Injected by tests and previews.
    private let makeEvents: (String, AppJobMonitor.Configuration) throws -> AsyncStream<AppJobMonitor.Event>
    /// How this model tells anyone a long job began and ended. A closure, so nothing
    /// here imports `UserNotifications`; the default is resolved in the body rather
    /// than in the signature, because a default argument is evaluated in a nonisolated
    /// context.
    private let notify: JobNotify
    /// The job in flight, captured when it starts, so a rename or a reconnection
    /// midway cannot change what the announcement is about.
    private var pending: JobNotificationPlan.Notice?

    init(
        session: RobotSession,
        events: ((String, AppJobMonitor.Configuration) throws -> AsyncStream<AppJobMonitor.Event>)? = nil,
        notify: JobNotify? = nil
    ) {
        self.session = session
        makeEvents = events ?? { [session] jobID, configuration in
            try session.appJobEvents(jobID: jobID, configuration: configuration)
        }
        self.notify = notify ?? { JobNotificationCenter.shared.receive($0) }
    }

    /// Why a job cannot start while another one runs.
    static let busyCaption: LocalizedStringResource = .reachy(
        "Another app is being installed, updated or removed on the robot. Try again when it is done."
    )

    var isBusy: Bool {
        if case .running = state {
            return true
        }
        return false
    }

    /// Whether a job here reports its log as it runs. Over the relay it does not:
    /// `apps.install` answers once, at the end, and the screen has to say so rather
    /// than show a console waiting for lines that never come.
    var streamsLog: Bool {
        !session.canInstallFromCatalogue
    }

    var operation: Operation? {
        switch state {
        case .idle: nil
        case let .running(operation), let .succeeded(operation),
             let .failed(operation, _), let .daemonRestarted(operation),
             let .unconfirmed(operation):
            operation
        }
    }

    /// Runs one job and answers the state it ended in.
    ///
    /// Nil when another job is in flight. The Robot tab's Talk and the Apps tab share
    /// this model, and a second job would take over the first one's log and its
    /// notification.
    @discardableResult
    func perform(_ operation: Operation) async -> State? {
        guard !isBusy else { return nil }
        await run(operation)
        // A cancelled call reports nothing (`fail(on:)`). It must not leave the
        // model busy either, or the guard above refuses every later job.
        if state == .running(operation) {
            state = .idle
        }
        return state
    }

    private func run(_ operation: Operation) async {
        let attemptID = session.connectionAttemptID
        state = .running(operation)
        announceStart(of: operation)
        log.clear()

        if case let .install(app) = operation, session.canInstallFromCatalogue {
            await installOverRelay(app, operation: operation)
            return
        }

        let jobID: String
        do {
            jobID = try await start(operation)
            // The job runs on the robot that accepted it. Its events must not be
            // read from another one.
            try session.checkConnection(attemptID)
        } catch {
            fail(on: error, operation: operation)
            return
        }

        do {
            for await event in try makeEvents(jobID, operation.configuration) {
                switch event {
                case let .line(line):
                    log.ingest(line)
                case .status:
                    // The terminal status arrives again as an outcome; showing it
                    // twice would just make the log noisier.
                    break
                case let .finished(outcome):
                    state = Self.state(for: outcome, operation: operation)
                    announce(Self.result(for: outcome))
                    return
                }
            }
        } catch {
            fail(on: error, operation: operation)
        }
    }

    func dismiss() {
        state = .idle
        log.clear()
    }

    /// The relay's install: one call, one answer, no job id and no log — the same
    /// outcomes a LAN job ends in, so the same two mappings apply.
    ///
    /// Except for a silence. On the LAN a job that outlived its budget is followed
    /// by an installed list the reader can go and check; over the relay there is
    /// none, and what is true instead is that asking again costs nothing — the
    /// daemon installs only what is missing. So it is `.unconfirmed` on screen
    /// rather than `.failed`, and the notification keeps `.unanswered`, which says
    /// exactly that much.
    private func installOverRelay(_ app: RobotApp, operation: Operation) async {
        let outcome: AppJobMonitor.Outcome
        do {
            outcome = try await session.installFromCatalogue(app)
        } catch {
            fail(on: error, operation: operation)
            return
        }
        state = outcome == .timedOut ? .unconfirmed(operation) : Self.state(for: outcome, operation: operation)
        announce(Self.result(for: outcome))
    }

    private func start(_ operation: Operation) async throws -> String {
        switch operation {
        case let .install(app):
            // A private Space cannot be installed by posting its `AppInfo`: the
            // files are only readable with the token the robot stores, so the
            // daemon has to fetch it through its own route.
            if app.isPrivate, let spaceID = app.spaceID {
                return try await session.installPrivateSpace(id: spaceID)
            }
            return try await session.installApp(app)
        case let .update(app):
            return try await session.updateApp(named: app.name)
        case let .remove(app):
            return try await session.removeApp(named: app.name)
        }
    }

    private static func state(for outcome: AppJobMonitor.Outcome, operation: Operation) -> State {
        switch outcome {
        case .succeeded:
            .succeeded(operation)
        case let .failed(reason):
            .failed(operation, reason ?? String(localized: .reachy("The robot did not say why.")))
        case .daemonRestarted:
            .daemonRestarted(operation)
        case .timedOut:
            .failed(
                operation,
                String(localized: .reachy("The robot took too long to answer. Check the app list before trying again."))
            )
        }
    }

    /// The announcement rides `AppJobMonitor.Outcome`, **not** `State`, and the two
    /// mappings are deliberately not one function.
    ///
    /// `state(for:operation:)` collapses `.timedOut` into `.failed`, which is right on
    /// screen — the sheet is in front of someone who can go and look — and wrong in a
    /// notification, where "failed" would be a verdict inferred from a timer about a
    /// register that simply never answered. Unifying the two is the one refactor that
    /// would break this silently.
    private static func result(for outcome: AppJobMonitor.Outcome) -> JobNotificationPlan.Result {
        switch outcome {
        case .succeeded:
            .succeeded(detail: nil)
        case let .failed(reason):
            .failed(reason ?? String(localized: .reachy("The robot did not say why.")))
        case .daemonRestarted:
            .inconclusive
        case .timedOut:
            .unanswered
        }
    }

    private func announceStart(of operation: Operation) {
        let app = operation.app
        let notice = JobNotificationPlan.Notice(
            key: .init(
                kind: operation.notificationKind,
                robotID: session.connectedRobotID,
                // The daemon's own name, never the title: a title is display text and
                // may change under a job that is already running.
                subject: app.name
            ),
            robotName: session.connectedIdentity?.name,
            subjectTitle: app.title,
            subjectID: app.id
        )
        pending = notice
        notify(.started(notice, at: Date()))
    }

    private func announce(_ result: JobNotificationPlan.Result) {
        guard let notice = pending else { return }
        pending = nil
        notify(.settled(notice, result, at: Date()))
    }

    /// A cancelled call is not a failure and is not drawn as one: the sheet the user
    /// was watching went away. `perform` then puts the model back to idle.
    /// `RobotSession.message(for:)` logs it either way.
    ///
    /// The announcement inherits that rule for free: a cancelled call returns before
    /// the assignment, so nothing is said about a job whose screen went away.
    private func fail(on error: any Error, operation: Operation) {
        guard let logged = RobotSession.message(for: error) else { return }
        let message = AppStoreRefusalCaption.sentence(for: error) ?? logged
        state = .failed(operation, message)
        announce(.failed(message))
    }
}

#if DEBUG
    extension AppInstallModel {
        /// One job parked mid-flight. `events` is stubbed rather than left at its
        /// default, which opens a socket.
        static func preview(
            state: State,
            session: RobotSession? = nil,
            log lines: [String] = []
        ) -> AppInstallModel {
            let model = AppInstallModel(
                session: session ?? .preview(),
                events: { _, _ in AsyncStream { $0.finish() } },
                // A preview must not put a banner on anybody's Lock Screen.
                notify: { _ in }
            )
            model.state = state
            for line in lines {
                model.log.ingest(line)
            }
            return model
        }
    }
#endif
