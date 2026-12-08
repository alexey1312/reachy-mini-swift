import Foundation
@testable import ReachyKit
import Testing

/// An app's page for a session over the relay. The robot's own address for it is a hint,
/// and the hardware id of whoever answers there is the proof (project rule 4).
@MainActor
@Suite("An app's page over the relay", .timeLimit(.minutes(1)))
struct RelayedAppPageTests {
    private static let robot = RobotIdentity(hardwareID: "hw-mine", name: "kitchen", daemonVersion: "1.16.0")

    /// What each host on this device's network answers.
    private final class Network: @unchecked Sendable {
        private let lock = NSLock()
        private let robots: [String: String]
        private var asked: Set<RobotAddress> = []

        init(_ robots: [String: String]) {
            self.robots = robots
        }

        var askedAddresses: Set<RobotAddress> {
            lock.withLock { asked }
        }

        func hardwareID(at address: RobotAddress) -> String? {
            lock.withLock {
                asked.insert(address)
                return robots[address.host]
            }
        }
    }

    private func session(_ identity: RobotIdentity = robot, link: RobotSession.Link = .remote) -> RobotSession {
        .preview(phase: .connected(identity), link: link)
    }

    private func app(
        _ customAppURL: String? = "http://0.0.0.0:8042",
        lan: String? = "http://192.168.1.95:8042"
    ) -> RobotApp {
        .preview(name: "reachy_mini_radio", installed: true, customAppURL: customAppURL, customAppLANURL: lan)
    }

    private func page(_ app: RobotApp, in network: Network, session: RobotSession? = nil) async -> String? {
        await (session ?? self.session())
            .relayedAppPage(for: app) { network.hardwareID(at: $0) }?
            .absoluteString
    }

    @Test("the robot's own address wins, and the daemon there is what is asked")
    func prefersTheRobotsAddress() async {
        let network = Network(["192.168.1.95": "hw-mine", "reachy-mini.local": "hw-mine"])

        #expect(await page(app(), in: network) == "http://192.168.1.95:8042")
        #expect(network.askedAddresses == [
            RobotAddress(host: "192.168.1.95"), RobotAddress(host: "reachy-mini.local"),
        ])
    }

    /// The café case: the same private address on another network.
    @Test("another robot, or another device, at that address is passed over")
    func passesOverAStranger() async {
        #expect(await page(app(), in: Network(["192.168.1.95": "hw-other"])) == nil)
        #expect(await page(app(), in: Network([:])) == nil)
        #expect(
            await page(app(), in: Network(["192.168.1.95": "hw-other", "reachy-mini.local": "hw-mine"]))
                == "http://reachy-mini.local:8042/"
        )
    }

    /// Daemons 1.13 to 1.15 list the app without the address.
    @Test("an older daemon is found by its name")
    func fallsBackToTheName() async {
        let app = app("http://0.0.0.0:8042/ui", lan: nil)

        #expect(session().offersRelayedAppPage(for: app))
        #expect(await page(app, in: Network(["reachy-mini.local": "hw-mine"])) == "http://reachy-mini.local:8042/ui")
    }

    /// The daemon passes a real host through as it is, so the field can name any site.
    @Test("an address that is not on a local network is never asked", arguments: [
        "http://203.0.113.7:8042", "http://example.com:8042", "http://100.64.0.3:8042",
        "http://172.32.0.1:8042", "https://192.168.1.95:8042", "http://192.168.1.95", "javascript:alert(1)",
    ])
    func refusesAForeignAddress(lan: String) async {
        let network = Network(["reachy-mini.local": "hw-mine"])

        #expect(await page(app(lan: lan), in: network) == "http://reachy-mini.local:8042/")
        #expect(network.askedAddresses == [RobotAddress(host: "reachy-mini.local")])
    }

    @Test("private and link-local addresses are local", arguments: [
        "10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.8.67", "169.254.3.4", "fd00::1", "fe80::1", "robot.local",
    ])
    func acceptsLocalHosts(host: String) {
        #expect(LocalHost.isOnLocalNetwork(host))
    }

    /// No page, a page for the robot alone, a robot that cannot be told from another one,
    /// and a LAN session, which has its own way.
    @Test("nothing is offered where nothing can be proved")
    func offersNothing() async {
        let network = Network(["reachy-mini.local": "", "192.168.1.95": ""])
        let nameless = session(RobotIdentity(hardwareID: "", name: "kitchen", daemonVersion: "1.16.0"))
        let unknown = session(RobotIdentity(hardwareID: nil, name: "kitchen", daemonVersion: "1.16.0"))

        #expect(!session().offersRelayedAppPage(for: app(nil, lan: nil)))
        #expect(!session().offersRelayedAppPage(for: app("http://127.0.0.1:8042", lan: nil)))
        #expect(!nameless.offersRelayedAppPage(for: app()))
        #expect(!unknown.offersRelayedAppPage(for: app()))
        #expect(!session(link: .lan(RobotAddress(host: "10.0.0.9"))).offersRelayedAppPage(for: app()))
        #expect(await page(app(), in: network, session: nameless) == nil)
        #expect(network.askedAddresses.isEmpty)
    }
}
