import ReachyDesign
import ReachyKit

/// The robot's Wi-Fi mode in the reader's words.
///
/// Two surfaces show it: the network card in Settings, over the LAN, and the recovery
/// console, over Bluetooth. One caption keeps them from saying the same fact two ways.
enum WiFiModeCaption {
    static func text(for status: WiFiStatus?) -> String {
        switch status?.mode {
        case .wlan: String(localized: .reachy("On a network"))
        case .hotspot: String(localized: .reachy("Its own hotspot"))
        case .disconnected: String(localized: .reachy("Not connected"))
        case .busy: String(localized: .reachy("Working…"))
        case nil: status == nil ? "—" : String(localized: .reachy("Unknown"))
        }
    }
}
