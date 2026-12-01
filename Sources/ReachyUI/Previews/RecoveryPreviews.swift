import ReachyKit
@testable import ReachyUI
import SwiftUI

// MARK: - Getting a link

#Preview("Recovery — scanning") {
    PreviewScene.bleConsole(.preview(stage: .scanning))
}

#Preview("Recovery — robots found") {
    PreviewScene.bleConsole(.preview(
        stage: .scanning,
        link: .preview(discovered: [.previewNear, .previewFar])
    ))
}

// What an advertisement adds to a scan, in the three shapes it comes in: a robot
// sending the block upstream describes, one sending somebody else's (printed as hex
// rather than decoded), and one sending none — which is every robot seen so far, and
// what `Recovery — robots found` above already captures.
#Preview("Recovery — advertised identity") {
    PreviewScene.bleConsole(.preview(
        stage: .scanning,
        link: .preview(discovered: [.previewAdvertising, .previewUnknownAdvert, .previewNear])
    ))
}

// The scan waits for the radio rather than failing, so the list fills in once Bluetooth is on.
#Preview("Recovery — Bluetooth off") {
    PreviewScene.bleConsole(.preview(stage: .scanning, link: .preview(availability: .poweredOff)))
}

#Preview("Recovery — no Bluetooth hardware") {
    PreviewScene.bleConsole(.preview(stage: .scanning, link: .preview(availability: .unsupported)))
}

// The phone keeps a pairing that the robot lost when it was reset. Only the person can remove it.
#Preview("Recovery — stale pairing") {
    PreviewScene.bleConsole(.preview(stage: .scanning, link: .preview(pairingIsStale: true)))
}

#Preview("Recovery — connect failed") {
    PreviewScene.bleConsole(.preview(
        stage: .scanning,
        link: .preview(discovered: [.previewNear]),
        errorMessage: "The robot did not answer in time."
    ))
}

// MARK: - Linked

// The journal reads without the code, which is the point: a robot too broken to unlock is
// exactly the one whose log is worth reading.
#Preview("Recovery — journal, locked") {
    PreviewScene.bleConsole(.preview(stage: .locked, log: PreviewScene.journalLines))
}

#Preview("Recovery — journal, quiet robot") {
    PreviewScene.bleConsole(.preview(stage: .unlocked))
}

// The robot's own `journalctl` exited. The lines already collected stay on screen — that is why
// the console passes no `failure:` to `LogConsoleView`.
#Preview("Recovery — journal stopped") {
    PreviewScene.bleConsole(.preview(
        stage: .locked,
        journalFailure: "Journal not running",
        log: PreviewScene.journalLines
    ))
}

// MARK: - Commands

#Preview("Recovery commands — locked") {
    PreviewScene.commands(.preview(stage: .locked))
}

#Preview("Recovery commands — unlocked") {
    PreviewScene.commands(.preview(stage: .unlocked))
}

#Preview("Recovery commands — wrong code") {
    PreviewScene.commands(.preview(stage: .locked, errorMessage: "Incorrect PIN"))
}

// An older daemon whose `commands/` directory is empty answers the literal `None`.
#Preview("Recovery commands — none offered") {
    PreviewScene.commands(.preview(stage: .unlocked, scripts: []))
}

// MARK: - Software reset

#Preview("Software reset — gates") {
    PreviewScene.softwareReset(.preview(stage: .unlocked))
}

// All four gates satisfied, so the button is armed and counting down.
#Preview("Software reset — armed") {
    PreviewScene.softwareReset(
        .preview(stage: .unlocked),
        acknowledged: true,
        typedID: "a1b2c3d4e5f60718",
        code: "4A7f9"
    )
}

// A robot that never reported an id cannot be confirmed, so the gate can never pass.
#Preview("Software reset — no hardware id") {
    PreviewScene.softwareReset(.preview(stage: .unlocked, link: .preview(hardwareID: nil)))
}

#Preview("Software reset — restoring") {
    PreviewScene.softwareReset(
        .preview(stage: .locked),
        dispatched: true,
        stillAnswering: true
    )
}

// The Bluetooth unit is separate from the daemon and stays up throughout, so no answer here is
// worth showing differently from a healthy reset.
#Preview("Software reset — no answer") {
    PreviewScene.softwareReset(
        .preview(stage: .locked),
        dispatched: true,
        stillAnswering: false
    )
}

// MARK: - Wi-Fi over Bluetooth

// The status the robot gave over Bluetooth: the network by name, the address off the
// characteristic, and the saved networks, which come only inside the PIN session.
#Preview("Recovery commands — Wi-Fi status") {
    PreviewScene.commands(.preview(stage: .unlocked, link: .previewOnHome()))
}

// A failed join leaves the robot on its own hotspot, with the robot's own reason.
#Preview("Recovery commands — Wi-Fi after a failed join") {
    PreviewScene.commands(.preview(stage: .unlocked, link: .previewAfterFailedJoin()))
}

// The network the robot is on is left out of the list, and a saved one needs no password.
#Preview("Recovery — change network") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .unlocked,
            link: .previewOnHome(),
            wifi: { $0.preview(selected: "Office") }
        ))
    }
    .preview()
}

// The scan is capped at 180 bytes, so a typed name is a required choice.
#Preview("Recovery — change network, typed name") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .unlocked,
            link: .previewOnHome(networks: ["Cafe", "Library"]),
            wifi: { $0.preview(manualSSID: "Guest Wi-Fi", password: "hunter2", hasScanned: true) }
        ))
    }
    .preview()
}

// The robot ended its session while the reader chose. The code comes back on this screen.
#Preview("Recovery — change network, code needed again") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .locked,
            link: .previewOnHome(),
            wifi: { $0.preview(selected: "Office") }
        ))
    }
    .preview()
}

#Preview("Recovery — joining a network") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .unlocked,
            link: .previewOnHome(),
            wifi: { $0.preview(phase: .joining(ssid: "Office"), previousNetwork: "Home") }
        ))
    }
    .preview()
}

#Preview("Recovery — joined a network") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .unlocked,
            link: .previewOnHome(),
            wifi: { $0.preview(phase: .joined(ssid: "Office", address: "192.168.7.20"), previousNetwork: "Home") }
        ))
    }
    .preview()
}

// The robot is on its hotspot now, and the network it left is still saved: the way back.
#Preview("Recovery — join failed, the way back") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .unlocked,
            link: .previewAfterFailedJoin(),
            wifi: {
                $0.preview(
                    phase: .failed(ssid: "Office", reason: BLELink.previewJoinFailure),
                    previousNetwork: "Home"
                )
            }
        ))
    }
    .preview()
}

// The robot refused the request before it tried the network, so it is still on Home.
#Preview("Recovery — join refused") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .unlocked,
            link: .previewOnHome(),
            wifi: { $0.preview(phase: .refused("The robot is busy with another network operation.")) }
        ))
    }
    .preview()
}

// The link failed after the password went out, so nothing says where the robot is now.
#Preview("Recovery — join unconfirmed") {
    NavigationHost {
        BLEWiFiScreen(console: .preview(
            stage: .unlocked,
            link: .previewOnHome(),
            wifi: { $0.preview(phase: .unconfirmed(ssid: "Office"), previousNetwork: "Home") }
        ))
    }
    .preview()
}

// MARK: - Fixtures

/// Not `private`: Prefire copies each body into a generated file, where a private
/// helper is out of reach.
@MainActor
extension BLELink {
    /// What `nmcli` says for a wrong password, as the robot passes it on.
    static let previewJoinFailure = "Connection activation failed: Secrets were required, but not provided."

    /// On Home, with three networks saved.
    static func previewOnHome(networks: [String] = []) -> BLELink {
        .preview(
            networkStatus: WiFiStatus(mode: .wlan, connected: "Home", known: ["Home", "Office", "Cafe"]),
            robotAddress: "192.168.1.42",
            networks: networks,
            savedNetworks: ["Home", "Office", "Cafe"]
        )
    }

    /// Back on its own hotspot after a failed join. In hotspot mode the robot names the
    /// hotspot's own connection, which the screen does not show as a network.
    static func previewAfterFailedJoin() -> BLELink {
        .preview(
            networkStatus: WiFiStatus(
                mode: .hotspot,
                connected: "Hotspot",
                known: ["Home", "Cafe"],
                error: previewJoinFailure
            ),
            robotAddress: "10.42.0.1",
            savedNetworks: ["Home", "Cafe"]
        )
    }
}
