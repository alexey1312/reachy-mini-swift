import ReachyKit
import SwiftUI

struct RobotTab: View {
    let session: RobotSession
    let router: ReachyRouter
    var talk: TalkModel?
    var conversation: ConversationModel?

    var body: some View {
        @Bindable var router = router
        return NavigationStack {
            RobotScreen(session: session, talk: talk, conversation: conversation)
                .hfAccountToolbar(isPresented: $router.showsAccount)
        }
    }
}
