import Foundation
import ReachyDesign
import ReachyKit

/// What a tool and a source are called on the screen.
///
/// The app's own tools come with no description, so the ones this build knows have a name
/// and a sentence here. Any other tool keeps what its source says.
enum SkillCaption {
    struct Words {
        let title: String
        let detail: String?
    }

    static func words(for tool: ConversationTool) -> Words {
        // A tool in the app's own folder can have the name of a built-in one and do something else.
        if tool.kind != .external, let known = known[bareName(tool)], tool.kind == .builtIn || isBundled(tool.source) {
            return Words(title: String(localized: known.title), detail: known.detail.map { String(localized: $0) })
        }
        let detail = tool.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return Words(title: prettified(bareName(tool)), detail: detail.isEmpty ? nil : detail)
    }

    /// A tool whose source is gone has only its identifier.
    static func title(ofMissing id: String) -> String {
        prettified(id.range(of: "__").map { String(id[$0.upperBound...]) } ?? id)
    }

    static func title(ofSource name: String) -> String {
        if let known = bundled[name] {
            return String(localized: known)
        }
        return name.split(separator: "/").last.map { prettified(String($0)) } ?? name
    }

    static func isBundled(_ source: String) -> Bool {
        bundled[source] != nil
    }

    /// The source's prefix means nothing to a reader, and neither does the one that
    /// Home Assistant puts on its own tools: `hass__HassTurnOn` is `TurnOn`.
    private static func bareName(_ tool: ConversationTool) -> String {
        guard tool.kind == .source, let range = tool.id.range(of: "__") else { return tool.id }
        let name = tool.id[range.upperBound...]
        return String(name.wholeMatch(of: /Hass([A-Z].*)/)?.output.1 ?? name)
    }

    /// `get_live_context` and `GetLiveContext` both read `Get live context`.
    static func prettified(_ identifier: String) -> String {
        let spaced = identifier
            .replacing(/([a-z0-9])([A-Z])/) { "\($0.output.1) \($0.output.2)" }
            .replacing(/[_\-]+/, with: " ")
            .trimmingCharacters(in: .whitespaces)
        let words = spaced.split(separator: " ").map { word in
            word.dropFirst().contains(where: \.isUppercase) ? String(word) : word.lowercased()
        }
        let sentence = words.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    private static let bundled: [String: LocalizedStringResource] = [
        "pollen-robotics/reachy-mini-search-tool": .reachy("Web search"),
        "pollen-robotics/reachy-mini-weather-tool": .reachy("Weather"),
        "pollen-robotics/reachy-mini-knowledge-tool": .reachy("Reachy help"),
    ]

    private struct Known {
        let title: LocalizedStringResource
        var detail: LocalizedStringResource?
    }

    /// App 1.3.1, `tools/` and the bundled Spaces.
    private static let known: [String: Known] = [
        "search_web": Known(
            title: .reachy("Search the web"),
            detail: .reachy("Looks up news and facts on the internet.")
        ),
        "get_weather": Known(
            title: .reachy("Today's weather"),
            detail: .reachy("Tells the temperature and the chance of rain for a place.")
        ),
        "get_info": Known(
            title: .reachy("About Reachy"),
            detail: .reachy("Reads Pollen's own pages about its robots.")
        ),
        "search_docs": Known(
            title: .reachy("Robot support"),
            detail: .reachy("Searches Pollen's help pages when something does not work.")
        ),
        "camera": Known(title: .reachy("Look"), detail: .reachy("Takes a picture when you ask what Reachy sees.")),
        "head_tracking": Known(title: .reachy("Follow faces"), detail: .reachy("Keeps its head turned to you.")),
        "sweep_look": Known(title: .reachy("Look around")),
        "move_head": Known(title: .reachy("Move its head")),
        "dance": Known(title: .reachy("Dance")),
        "stop_dance": Known(title: .reachy("Stop dancing")),
        "play_emotion": Known(title: .reachy("Show emotions")),
        "stop_emotion": Known(title: .reachy("Stop an emotion")),
        "idle_do_nothing": Known(
            title: .reachy("Stay still"),
            detail: .reachy("Lets Reachy do nothing while nobody speaks.")
        ),
        "remember": Known(title: .reachy("Remember facts")),
        "forget": Known(title: .reachy("Forget facts")),
        "get_time": Known(title: .reachy("Tell the time")),
        "volume_control": Known(title: .reachy("Change its volume")),
        "robot_status": Known(title: .reachy("Check its own state")),
        "go_to_sleep": Known(
            title: .reachy("Go to sleep when asked"),
            detail: .reachy("Ends the conversation when you ask for it.")
        ),
        "create_accessory_personality": Known(title: .reachy("Make a personality for a hat")),
    ]
}
