import ReachyKit
@testable import ReachyUI
import SwiftUI

/// The Robot screen with its one-tap conversation (`RobotTalkSection`).
///
/// A file of its own because `PreviewScenes.swift` is at SwiftLint's 400-line limit.
extension PreviewScene {
    static func robotTalk(_ session: RobotSession, talk: TalkModel) -> some View {
        // No app, no conversation: a live one would move Reachy's face on the Link row.
        let phase: ConversationModel.Phase = session.runningApp == nil ? .preparing : .live
        return NavigationHost {
            RobotScreen(session: session, talk: talk, conversation: .preview(phase: phase))
        }
        .preview()
    }
}
