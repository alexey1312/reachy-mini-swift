import ReachyKit
@testable import ReachyUI
import SwiftUI

/// Not `private`: Prefire copies each preview body into a generated file.
@MainActor
extension PreviewScene {
    /// Optional arguments rather than `= .preview()`: a defaulted argument whose value is
    /// `@MainActor` compiles in SwiftPM and not in the `Apps/` targets.
    static func emotionWheel(_ session: RobotSession? = nil, model: EmotionWheelModel? = nil) -> some View {
        NavigationHost {
            EmotionWheelScreen(session: session ?? .preview(), model: model ?? .preview())
        }
        .preview()
    }
}

// Pollen's library as listed today: every cell has a move, and the gestures follow.
#Preview("Emotions — wheel") {
    PreviewScene.emotionWheel()
}

// A move that plays: its sector lit, its name in the centre, and the strip the Moves
// screen shows.
#Preview("Emotions — playing") {
    PreviewScene.emotionWheel(
        .preview(moveActivity: .playing(.preview(move: "cheerful1", dataset: EmotionCatalogue.dataset))),
        model: .preview(lastPlayed: "cheerful1")
    )
}

// A sleeping robot: the banner, and no cell to tap.
#Preview("Emotions — asleep") {
    PreviewScene.emotionWheel(.preview(status: .preview(motorMode: .disabled)))
}

// A library this robot answered as empty.
#Preview("Emotions — empty") {
    PreviewScene.emotionWheel(model: .preview(moves: []))
}

// Most of the library missing: the cells without a move are faint and do nothing.
#Preview("Emotions — part of the library") {
    PreviewScene.emotionWheel(model: .preview(moves: ["cheerful1", "sad1", "rage1", "yes1", "no1"]))
}
