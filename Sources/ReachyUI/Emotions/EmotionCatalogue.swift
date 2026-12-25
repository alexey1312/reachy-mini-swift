import Foundation
import ReachyDesign
import ReachyKit

/// One of the eight families on the emotion wheel, in the wheel's order.
enum EmotionFamily: Int, CaseIterable, Hashable, Sendable {
    case joy
    case trust
    case fear
    case surprise
    case sadness
    case disgust
    case anger
    case anticipation

    var title: LocalizedStringResource {
        switch self {
        case .joy: .reachy("Joy")
        case .trust: .reachy("Trust")
        case .fear: .reachy("Fear")
        case .surprise: .reachy("Surprise")
        case .sadness: .reachy("Sadness")
        case .disgust: .reachy("Disgust")
        case .anger: .reachy("Anger")
        case .anticipation: .reachy("Curiosity")
        }
    }
}

/// How strong a feeling is. The wheel draws `strong` nearest its centre.
enum EmotionIntensity: Int, CaseIterable, Hashable, Sendable, Comparable {
    case mild
    case medium
    case strong

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .mild: .reachy("Mild")
        case .medium: .reachy("Medium")
        case .strong: .reachy("Strong")
        }
    }
}

/// One cell of the wheel: a family at a strength.
struct EmotionCell: Hashable, Sendable {
    let family: EmotionFamily
    let intensity: EmotionIntensity

    init(_ family: EmotionFamily, _ intensity: EmotionIntensity) {
        self.family = family
        self.intensity = intensity
    }
}

/// Pollen's emotions library, sorted onto a wheel of eight families and three strengths.
///
/// **The grouping is this app's own.** The dataset is a folder of recordings named
/// `cheerful1`, `rage1`, `go_away1`, and nothing behind them says what any of them
/// means. The families follow Plutchik's wheel, which names eight; "curiosity" stands
/// for its anticipation, because that is what the recordings show.
///
/// A name is matched without its trailing number, so a `sad3` that Pollen adds later
/// joins `sad1` and `sad2`. A name the table does not know is a gesture, never lost:
/// the screen lists the gestures under the wheel.
enum EmotionCatalogue {
    static let dataset = "pollen-robotics/reachy-mini-emotions-library"

    /// By stem, the name without its trailing number.
    static let table: [String: EmotionCell] = {
        var table: [String: EmotionCell] = [:]
        for (cell, stems) in families {
            for stem in stems {
                table[stem] = cell
            }
        }
        return table
    }()

    private static let families: [(EmotionCell, [String])] = [
        (EmotionCell(.joy, .mild), ["serenity", "relief"]),
        (EmotionCell(.joy, .medium), ["cheerful", "proud", "success"]),
        (EmotionCell(.joy, .strong), ["enthusiastic", "laughing", "electric"]),
        (EmotionCell(.trust, .mild), ["welcoming", "understanding"]),
        (EmotionCell(.trust, .medium), ["grateful", "helpful", "calming"]),
        (EmotionCell(.trust, .strong), ["loving"]),
        (EmotionCell(.fear, .mild), ["anxiety", "uncertain", "shy"]),
        (EmotionCell(.fear, .medium), ["scared", "uncomfortable"]),
        (EmotionCell(.fear, .strong), ["fear"]),
        (EmotionCell(.surprise, .mild), ["oops", "confused", "lost", "incomprehensible"]),
        (EmotionCell(.surprise, .medium), ["surprised"]),
        (EmotionCell(.surprise, .strong), ["amazed"]),
        (EmotionCell(.sadness, .mild), ["downcast", "resigned", "lonely", "tired"]),
        (EmotionCell(.sadness, .medium), ["sad", "exhausted"]),
        (EmotionCell(.sadness, .strong), ["dying"]),
        (EmotionCell(.disgust, .mild), ["boredom", "indifferent"]),
        (EmotionCell(.disgust, .medium), ["displeased", "contempt"]),
        (EmotionCell(.disgust, .strong), ["disgusted"]),
        (EmotionCell(.anger, .mild), ["impatient", "irritated"]),
        (EmotionCell(.anger, .medium), ["frustrated", "reprimand"]),
        (EmotionCell(.anger, .strong), ["furious", "rage"]),
        (EmotionCell(.anticipation, .mild), ["waiting", "attentive"]),
        (EmotionCell(.anticipation, .medium), ["curious", "thoughtful"]),
        (EmotionCell(.anticipation, .strong), ["inquiring"]),
    ]

    /// `sad2` → `sad`. A name that ends in no digit is its own stem.
    static func stem(of move: String) -> String {
        String(move.reversed().drop(while: \.isNumber).reversed())
    }

    static func cell(for move: String) -> EmotionCell? {
        table[stem(of: move)]
    }

    /// The moves the robot listed, sorted onto the wheel and into the gestures.
    struct Grouping: Equatable, Sendable {
        var cells: [EmotionCell: [String]] = [:]
        /// Every move the wheel does not place: yes, no, come here, a dance, sleep.
        var gestures: [String] = []

        func moves(in cell: EmotionCell) -> [String] {
            cells[cell] ?? []
        }

        var isEmpty: Bool {
            cells.isEmpty && gestures.isEmpty
        }
    }

    /// The sector of the move that plays. Nil for a gesture, for a move of another library,
    /// and for a move that this app did not start, which the robot does not name.
    static func cell(playing playback: RobotSession.MovePlayback?) -> EmotionCell? {
        guard let identity = playback?.identity, identity.dataset == dataset else { return nil }
        return cell(for: identity.move)
    }

    static func group(_ moves: [String]) -> Grouping {
        var grouping = Grouping()
        for move in moves {
            if let cell = cell(for: move) {
                grouping.cells[cell, default: []].append(move)
            } else {
                grouping.gestures.append(move)
            }
        }
        return grouping
    }
}
