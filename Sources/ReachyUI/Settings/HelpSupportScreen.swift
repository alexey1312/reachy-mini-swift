import ReachyDesign
import ReachyKit
import SwiftUI

/// Where to go when something does not work: this app's own pages, Pollen's pages
/// about the robot, and the connection journal.
///
/// Two owners, kept apart on screen: a reader with a robot problem needs Pollen, and
/// one with an app problem needs this app's issue tracker. Mixing them sends both
/// to the wrong place.
struct HelpSupportScreen: View {
    let session: RobotSession

    @Environment(ReachyRouter.self) private var router: ReachyRouter?

    var body: some View {
        Form {
            if isConnected {
                Section {
                    Button(.reachy("Check the robot"), systemImage: "checklist") {
                        router?.showsRobotCheck = true
                    }
                } footer: {
                    Text(
                        .reachy("Checks the motors, camera, microphones and sound, and writes a report for support.")
                    )
                }
            }
            Section {
                link(
                    .reachy("Troubleshooting"),
                    systemImage: "wrench.and.screwdriver",
                    to: SupportLinks.troubleshooting
                )
                link(.reachy("Reachy Mini documentation"), systemImage: "book", to: SupportLinks.documentation)
                link(
                    .reachy("Pollen's community on Discord"),
                    systemImage: "bubble.left.and.bubble.right",
                    to: SupportLinks.discord
                )
            } header: {
                Text(.reachy("Reachy Mini"))
            } footer: {
                Text(.reachy("Pollen Robotics makes Reachy Mini and answers questions about the robot itself."))
            }
            Section {
                link(.reachy("Support page"), systemImage: "questionmark.circle", to: SupportLinks.supportPage)
                link(.reachy("Report a problem"), systemImage: "ladybug", to: SupportLinks.issues)
                link(.reachy("Privacy policy"), systemImage: "hand.raised", to: SupportLinks.privacy)
            } header: {
                Text(.reachy("This app"))
            } footer: {
                Text(
                    .reachy(
                        "This app is not made by Pollen Robotics. Report a problem with the app here, not to Pollen."
                    )
                )
            }
            Section {
                NavigationLink {
                    DiagnosticsScreen(session: session)
                } label: {
                    Label(.reachy("About & diagnostics"), systemImage: "stethoscope")
                }
            } footer: {
                Text(.reachy("The app's version and its recent connection events, to copy into a report."))
            }
        }
        .formStyle(.grouped)
        .readablePage()
        .navigationTitle(.reachy("Help & support"))
    }

    /// The screen opens from the connect gate as well, where there is no robot to check.
    private var isConnected: Bool {
        if case .connected = session.phase {
            true
        } else {
            false
        }
    }

    private func link(_ title: LocalizedStringResource, systemImage: String, to url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: systemImage)
        }
    }
}

/// The settings row that opens it, between Advanced and the rating row.
struct HelpSupportSection: View {
    let session: RobotSession

    var body: some View {
        Section {
            NavigationLink {
                HelpSupportScreen(session: session)
            } label: {
                Label(.reachy("Help & support"), systemImage: "lifepreserver")
            }
        }
    }
}

/// Every address the help screen opens, in one place so a test can read them.
enum SupportLinks {
    static let troubleshooting = url("https://huggingface.co/docs/reachy_mini/troubleshooting")
    static let documentation = url("https://huggingface.co/docs/reachy_mini/index")
    static let discord = url("https://discord.gg/2bAhWfXme9")
    static let supportPage = url("https://alexey1312.github.io/reachy-mini-swift/support.html")
    static let issues = url("https://github.com/alexey1312/reachy-mini-swift/issues")
    static let privacy = url("https://alexey1312.github.io/reachy-mini-swift/privacy.html")

    static let all = [troubleshooting, documentation, discord, supportPage, issues, privacy]

    /// The literals above are constants, so a bad one is a programmer error that the
    /// tests catch at once.
    private static func url(_ string: String) -> URL {
        guard let url = URL(string: string) else { preconditionFailure("not a URL: \(string)") }
        return url
    }
}
