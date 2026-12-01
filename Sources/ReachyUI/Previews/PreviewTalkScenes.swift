import ReachyKit
@testable import ReachyUI
import SwiftUI

/// The Robot screen with its one-tap conversation (`RobotTalkSection`).
///
/// A file of its own because `PreviewScenes.swift` is at SwiftLint's 400-line limit.
extension PreviewScene {
    static func robotTalk(_ session: RobotSession, talk: TalkModel) -> some View {
        NavigationHost {
            RobotScreen(session: session, talk: talk, conversation: .preview())
        }
        .preview()
    }
}
