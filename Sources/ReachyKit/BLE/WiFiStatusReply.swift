import Foundation
import ReachyJSON

/// Reads the robot's `WIFI_STATUS` reply, whole or cut.
///
/// The reply is one notification, and a notification carries only what fits the link.
/// The robot writes the fields in a fixed order (`_wifi_status`): `mode` and `connected`
/// first, the saved networks next (inside the PIN session only), and `error` last. So a
/// cut reply loses its end — the saved list, and the end of the reason a join failed —
/// and keeps the two fields that say where the robot is.
enum WiFiStatusReply {
    static func status(in raw: String) -> WiFiStatus? {
        if let whole = try? JSONCodec.daemon.decode(WiFiStatus.self, from: Data(raw.utf8)) {
            return whole
        }
        return salvage(raw)
    }

    /// The fields that arrived before the cut. The saved list is left out: a list cut
    /// short reads as a robot that forgot the rest, and a password it keeps would then be
    /// asked for again.
    static func salvage(_ raw: String) -> WiFiStatus? {
        guard raw.hasPrefix("{"),
              let mode = field("mode", in: raw), mode.isComplete,
              let connected = field("connected", in: raw), connected.isComplete
        else { return nil }
        let error = field("error", in: raw)
        return WiFiStatus(
            mode: mode.value.flatMap(WiFiStatus.Mode.init(rawValue:)),
            connected: connected.value,
            known: nil,
            // A reason cut short is still the robot's reason. The ellipsis says it is cut.
            error: error.flatMap { field in field.value.map { field.isComplete ? $0 : $0 + "…" } }
        )
    }

    /// The value of `"key":` in a JSON object that may be cut: nil for `null`, the text
    /// up to the closing quote, or the text up to the cut with `isComplete` false.
    private static func field(_ key: String, in raw: String) -> (value: String?, isComplete: Bool)? {
        guard let start = raw.range(of: "\"\(key)\":")?.upperBound else { return nil }
        let rest = raw.unicodeScalars[start...]
        if rest.starts(with: "null".unicodeScalars) {
            return (nil, true)
        }
        guard rest.first == "\"" else { return nil }
        var text = String.UnicodeScalarView()
        var index = rest.index(after: rest.startIndex)
        while index < rest.endIndex {
            let scalar = rest[index]
            if scalar == "\"" {
                return (String(text), true)
            }
            guard scalar == "\\" else {
                text.append(scalar)
                index = rest.index(after: index)
                continue
            }
            // An escape the cut split in two is dropped, with everything after it.
            guard let (unescaped, next) = unescape(in: rest, after: index) else {
                return (String(text), false)
            }
            text.append(unescaped)
            index = next
        }
        return (String(text), false)
    }

    /// The escape that starts at the backslash at `index`, and where the text after it
    /// starts. Nil when the cut fell inside it.
    private static func unescape(
        in scalars: Substring.UnicodeScalarView,
        after index: Substring.UnicodeScalarView.Index
    ) -> (Unicode.Scalar, Substring.UnicodeScalarView.Index)? {
        let letter = scalars.index(after: index)
        guard letter < scalars.endIndex else { return nil }
        let next = scalars.index(after: letter)
        switch scalars[letter] {
        case "n": return ("\n", next)
        case "t": return ("\t", next)
        case "r": return ("\r", next)
        case "u":
            // Python writes a control character as `\u00XX`; nothing else is escaped that way.
            guard let end = scalars.index(next, offsetBy: 4, limitedBy: scalars.endIndex),
                  let code = UInt32(String(String.UnicodeScalarView(scalars[next ..< end])), radix: 16),
                  let scalar = Unicode.Scalar(code)
            else { return nil }
            return (scalar, end)
        // `\"`, `\\` and `\/` stand for themselves.
        default: return (scalars[letter], next)
        }
    }
}
