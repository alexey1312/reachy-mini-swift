import HuggingFaceAuth
import ReachyDesign
import ReachyKit
import ReachySSH
@testable import ReachyUI
import SwiftUI

/// The Settings tab's scenes, and the screens reached from it.
///
/// Split out of `PreviewScenes.swift` because that file sat exactly on SwiftLint's
/// 400-line limit and its enum body on the 300-line one, so the next scene added
/// anywhere in it failed the lint. `NavigationHost` and `View.preview()` are in
/// `PreviewHost.swift` rather than file-private here, which is what makes a second
/// file possible at all — see the note at the foot of `PreviewScenes.swift`.
@MainActor
extension PreviewScene {
    static func settings(_ session: RobotSession) -> some View {
        NavigationHost {
            SettingsScreen(session: session)
        }
        .preview()
    }

    /// The usage data switch on its own.
    ///
    /// The screen draws it only after a read, which no capture makes, so every
    /// `Settings —` reference stays as it was and these carry the section's states.
    static func telemetrySection(_ model: RobotTelemetryModel) -> some View {
        Form {
            TelemetrySection(session: .preview(), model: model)
        }
        .formStyle(.grouped)
        .preview()
    }

    /// The attribution section on its own.
    ///
    /// Captured here rather than through `SettingsScreen` for the same reason the
    /// Advanced group is: it is the last section of a long form and sits below the
    /// fold on both snapshot devices, so it would appear in no reference at all.
    static func acknowledgements() -> some View {
        Form {
            AcknowledgementsSection()
        }
        .formStyle(.grouped)
        .preview()
    }

    /// The review row on its own, for the reason `acknowledgements()` is: it sits
    /// just above that section, below the fold on both snapshot devices.
    static func rateApp() -> some View {
        Form {
            RateAppSection()
        }
        .formStyle(.grouped)
        .preview()
    }

    /// The help screen, pushed the way Settings pushes it. Its one state is the whole
    /// screen: every row is a link, and none of them reads anything.
    static func helpSupport() -> some View {
        NavigationHost {
            HelpSupportScreen(session: .preview())
        }
        .preview()
    }

    /// The Advanced group on its own, open.
    ///
    /// Captured here rather than through `SettingsScreen`, where it sits below the
    /// fold on both snapshot devices and so appears in no reference at all.
    static func advancedScreen(_ session: RobotSession, developerTools: Bool = true) -> some View {
        // An `if`, not a ternary: unifying a `@MainActor` closure with `nil` sends
        // the type checker into "failed to produce diagnostic for expression", which
        // names this function and says nothing about why. And `swift build` cannot
        // catch it — `Previews/` is excluded from the SwiftPM target, so only
        // `mise run project` plus a snapshot build sees this file at all.
        var developer: (@MainActor () -> AnyView)?
        if developerTools {
            developer = { AnyView(Text(verbatim: "Developer tools")) }
        }
        return NavigationHost {
            AdvancedScreen(session: session)
        }
        .environment(\.reachyDeveloperScreen, developer)
        .preview()
    }

    /// The robot's own file system. Every state is injected: the screen's `.task`
    /// is inert under `reachyPreviewMode`, so nothing here opens a socket.
    static func robotFiles(_ model: RobotFilesModel) -> some View {
        NavigationHost {
            RobotFilesScreen(model: model)
        }
        .preview()
    }

    static func yourReachies(
        _ state: YourReachiesModel.State,
        refreshFailure: String? = nil
    ) -> some View {
        NavigationHost {
            YourReachiesScreen(
                model: .preview(state, refreshFailure: refreshFailure),
                connect: { _ in },
                // The real destination: a pushed view costs nothing until it is
                // pushed, so the preview carries the one the app pushes rather
                // than a placeholder that would hide a broken link.
                signIn: { HFSignInScreen(session: .preview(), model: .preview()) }
            )
        }
        .preview()
    }

    /// The way in that «Your Reachies» pushes. Nothing is connected in this state —
    /// that is why the list was empty — so the plain preview client, which does not
    /// speak `HFAuthClient`, leaves the account half standing alone.
    static func hfSignIn(model: HFSignInModel? = nil) -> some View {
        NavigationHost {
            HFSignInScreen(session: .preview(), model: model ?? .preview())
        }
        .preview()
    }

    /// The same card over the relay, where the robot half shrinks to the one control
    /// the data channel carries. `PreviewRemoteRobotClient` speaks `RobotUnlinkClient`
    /// and not `HFAuthClient`, which is exactly the shape a relayed session has.
    static func hfAccountOverTheRelay(model: HFSignInModel? = nil) -> some View {
        Form {
            HFAccountSection(
                session: .preview(address: nil, link: .remote, client: PreviewRemoteRobotClient()),
                model: model ?? .preview(state: .signedIn(username: "alexey1312"))
            )
        }
        .formStyle(.grouped)
        .preview()
    }

    /// The account card on its own. The robot half only renders when the session's
    /// client speaks `HFAuthClient`, so the preview client is the one that does.
    static func hfAccount(
        model: HFSignInModel? = nil,
        robotAccount: HFAuthStatus? = nil,
        relay: RelayStatus? = nil,
        linkError: String? = nil,
        deviceLogin: RobotDeviceLogin? = nil,
        // The daemon's version decides which way the robot links — a device code
        // from 1.10.0, a copied token before — and whether 1.12's one-time sign-out
        // is worth mentioning. Nil is a version this client cannot read.
        daemonVersion: String? = nil
    ) -> some View {
        Form {
            HFAccountSection(
                session: .preview(
                    status: .preview(version: daemonVersion),
                    client: PreviewHFRobotClient(
                        account: robotAccount ?? HFAuthStatus(isLoggedIn: false),
                        relay: relay ?? RelayStatus(state: .stopped, isConnected: false)
                    )
                ),
                model: model ?? .preview(),
                robotLink: .preview(
                    robotAccount: robotAccount ?? HFAuthStatus(isLoggedIn: false),
                    relay: relay
                        ?? RelayStatus(state: .stopped, message: "Relay not initialized", isConnected: false),
                    linkError: linkError,
                    deviceLogin: deviceLogin
                )
            )
        }
        .formStyle(.grouped)
        .preview()
    }

    /// The sheet that moves the robot to another network. `NavigationHost` for the
    /// title, and a seeded model because the scan is skipped in preview mode.
    static func wifiJoin(_ model: WiFiJoinModel) -> some View {
        NavigationHost {
            WiFiJoinSheet(session: .preview(), model: model) {}
        }
        .preview()
    }

    static func updateCard(
        _ state: SystemUpdateModel.State,
        log: [String] = [],
        daemonVersion: String? = nil
    ) -> some View {
        Form {
            SystemUpdateCard(
                session: .preview(status: .preview(version: daemonVersion)),
                model: .preview(state: state, log: log)
            )
        }
        .formStyle(.grouped)
        .preview()
    }

    /// `runningApp` is the interesting axis: it is what blocks the uninstall, and
    /// it belongs to the session rather than to the model, so it is parked there.
    ///
    /// `nil` rather than `= .preview()`: a defaulted argument whose value is
    /// `@MainActor` compiles under SwiftPM and fails in the `Apps/` targets,
    /// where it is evaluated nonisolated. The card already builds its own.
    static func maintenanceCard(
        _ model: MaintenanceModel? = nil,
        runningApp: RobotAppStatus? = nil
    ) -> some View {
        Form {
            MaintenanceCard(session: .preview(runningApp: runningApp), model: model)
        }
        .formStyle(.grouped)
        .preview()
    }

    static func wifiCard(
        status: WiFiStatus? = nil,
        joinError: String? = nil,
        loadFailure: String? = nil
    ) -> some View {
        Form {
            WiFiSettingsCard(
                session: .preview(),
                model: .preview(status: status, joinError: joinError, loadFailure: loadFailure)
            )
        }
        .formStyle(.grouped)
        .preview()
    }

    static func daemonUpdate(
        _ requirement: DaemonUpdateRequirement,
        state: SystemUpdateModel.State = .idle
    ) -> some View {
        NavigationHost {
            DaemonUpdateScreen(
                // The version the handshake halted on, which is what a real session
                // holds here — and what closes the beta channel (#153).
                session: .preview(status: .preview(version: requirement.reported)),
                requirement: requirement,
                model: .preview(state: state)
            )
        }
        .preview()
    }

    /// The job-notification opt-in on its own.
    ///
    /// Its own scene rather than through `SettingsScreen`, where it sits below the
    /// fold on both snapshot devices — the same reason `advancedScreen` exists.
    static func notificationSettings(
        on: Bool,
        authorization: PermissionState = .granted
    ) -> some View {
        NavigationHost {
            Form {
                NotificationsSection.preview(on: on, authorization: authorization)
            }
            .formStyle(.grouped)
        }
        .preview()
    }

    /// The diagnostics screen, pushed from Advanced.
    ///
    /// Every value that would move between runs is pinned: the journal is a
    /// preview journal at fixed times, never `ConnectionJournal.shared`, the app's
    /// version is handed in rather than read off the bundle, and the time zone is UTC
    /// so a row draws the same time on any machine that records it.
    ///
    /// `session` is `nil` rather than `= .preview()`, for the reason
    /// `maintenanceCard` gives.
    static func diagnostics(
        _ journal: ConnectionJournal,
        session: RobotSession? = nil
    ) -> some View {
        NavigationHost {
            DiagnosticsScreen(
                session: session ?? .preview(),
                journal: journal,
                app: AppVersion(version: "1.0", build: "100")
            )
        }
        .environment(\.timeZone, .gmt)
        .preview()
    }

    /// The console body on its own. It has three callers with three different sources, so it is
    /// worth snapshotting apart from any of them.
    static func consoleView(
        _ model: LogConsoleModel? = nil,
        source: String = "192.168.1.42",
        emptyDescription: String = "Daemon logs come from journalctl on the robot.",
        failure: String? = nil
    ) -> some View {
        NavigationHost {
            LogConsoleView(
                model: model ?? .preview(),
                source: source,
                emptyDescription: emptyDescription,
                failure: failure
            )
        }
        .preview()
    }
}
