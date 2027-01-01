import HuggingFaceAuth
import ReachyDesign
import ReachyKit
import SwiftUI

/// Where a web app lives: on the root, above the gate and the shell.
///
/// A cover under the shell would go with it when the robot cannot be taken back and
/// the gate comes up. The page, and the robot session it holds, would go too.
///
/// This only tells the visit what happens around it, and shows what the visit says.
struct RootJSApps: ViewModifier {
    let session: RobotSession
    let hfAccount: HFAccount
    let host: JSAppVisitHost
    let handover: JSAppHandover
    let links: JSAppHandover.Links

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.reachyPreviewMode) private var previewMode
    #if os(iOS) || os(visionOS)
        @Environment(\.windowScene) private var windowScene
    #endif

    func body(content: Content) -> some View {
        content
            .environment(host)
            .modifier(JSAppQuestion(host: host, isCovered: false))
            .alert(
                Text(JSAppFailureText.openTitle),
                isPresented: showsRefusal,
                presenting: refusal
            ) { _ in
                Button(.reachy("Close"), role: .cancel) {}
            } message: { refusal in
                Text(verbatim: refusal.message)
            }
        #if os(iOS) || os(visionOS)
            .fullScreenCover(isPresented: isCovered) { cover }
        #else
            .sheet(isPresented: isCovered) {
                cover
                    .frame(minWidth: 720, minHeight: 600)
                    .interactiveDismissDisabled()
            }
        #endif
            .onAppear {
                handover.links = links
                #if os(iOS) || os(visionOS)
                    handover.presentingWindow = { [windowScene] in windowScene?.current?.keyWindow }
                #endif
            }
            .onChange(of: colorScheme, initial: true) { _, scheme in
                handover.theme = JSAppEmbed.Theme(scheme)
            }
            .onChange(of: hfAccount.username) { old, _ in
                guard !previewMode, old != nil else { return }
                host.send(.signedOut)
            }
            .onChange(of: session.connectedIdentity?.deduplicationKey) { old, _ in
                guard !previewMode, old != nil else { return }
                host.send(.robotLost)
            }
            .onChange(of: scenePhase) { _, phase in
                guard !previewMode else { return }
                host.send(.background(phase == .background))
            }
    }

    private var cover: some View {
        JSAppVisitScreen(host: host)
            .modifier(JSAppQuestion(host: host, isCovered: true))
    }

    /// Nothing but the visit closes the cover.
    private var isCovered: Binding<Bool> {
        Binding { host.state.isCovered } set: { _ in }
    }

    private var refusal: JSAppFailureText? {
        if case let .refused(failure) = host.state.phase {
            JSAppFailureText(failure: failure)
        } else {
            nil
        }
    }

    private var showsRefusal: Binding<Bool> {
        Binding { refusal != nil } set: { isPresented in
            if !isPresented {
                host.send(.dismissFailure)
            }
        }
    }
}

/// The question before an open over an app that runs on the robot. Mounted twice: on
/// the root for a first try, and in the cover for a second one, because a dialog comes
/// up only on the topmost presentation.
private struct JSAppQuestion: ViewModifier {
    let host: JSAppVisitHost
    let isCovered: Bool

    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                Text(verbatim: prompt?.title ?? ""),
                isPresented: $isPresented,
                titleVisibility: .visible,
                presenting: prompt
            ) { prompt in
                Button(prompt.confirm, role: .destructive) { host.send(.stopRunningApp) }
                Button(.reachy("Cancel"), role: .cancel) { host.send(.keepRunningApp) }
            } message: { prompt in
                Text(verbatim: prompt.message)
            }
            .onChange(of: prompt != nil, initial: true) { _, isAsked in
                isPresented = isAsked
            }
            // A tap outside the dialog runs no button. The pause lets a button that did
            // run be heard first, and the ticket keeps a newer question up.
            .onChange(of: isPresented) { _, isPresented in
                guard !isPresented, prompt != nil else { return }
                let ticket = host.state.ticket
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard host.state.ticket == ticket else { return }
                    host.send(.keepRunningApp)
                }
            }
    }

    private var prompt: JSAppOpenPrompt? {
        guard case let .asking(running) = host.state.phase, host.state.isCovered == isCovered else { return nil }
        return JSAppOpenPrompt(running: running)
    }
}
