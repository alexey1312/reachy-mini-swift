import ReachyDesign
import ReachyKit
import ReachyWidgetUI
import SwiftUI

/// A web app on the whole screen, with the steps around its page: the robot let go,
/// the app opening, the app itself, the robot put to sleep and taken back, and a
/// failure.
///
/// Closing is never a swipe. The page has the robot, and it gives it back by putting
/// it to sleep when asked, which takes a few seconds that the reader is shown.
///
/// `.live` has no preview and cannot have one: the page is the whole of it, and a web
/// view renders nothing headless.
struct JSAppVisitScreen: View {
    let host: JSAppVisitHost
    @State private var showsDetails = false
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.reachyPreviewMode) private var previewMode

    var body: some View {
        NavigationStack {
            ZStack {
                // Mounted from its first step on, under the steps: the page has to run
                // to reach the robot, and to put it to sleep at the end.
                if let page = host.page {
                    JSAppWebView(page: page) { openURL($0) }
                        .id(page.id)
                        .ignoresSafeArea(edges: .bottom)
                        .accessibilityHidden(!isLive)
                }
                if !isLive {
                    surroundings
                }
            }
            .navigationTitle(Text(verbatim: host.state.app?.title ?? ""))
            #if os(iOS) || os(visionOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        ReachySheetDismissButton { host.send(.close) }
                            .disabled(!canClose)
                    }
                }
        }
        .keepsScreenAwake(host.isVisiting)
        .onChange(of: colorScheme) { _, scheme in
            host.page?.themeChanged(JSAppEmbed.Theme(scheme))
        }
    }

    private var isLive: Bool {
        if case let .open(page) = host.state.phase {
            page.step == .live
        } else {
            false
        }
    }

    private var canClose: Bool {
        switch host.state.phase {
        case .leaving, .returning: false
        default: true
        }
    }

    private var surroundings: some View {
        Group {
            if case let .failed(failure) = host.state.phase {
                failed(JSAppFailureText(failure: failure, wasLive: host.state.wasLive))
            } else {
                progress(JSAppVisitSteps(host.state))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .groupedPageBackground()
    }

    private func progress(_ steps: JSAppVisitSteps) -> some View {
        Form {
            if let app = host.state.app {
                Section {
                    VStack(spacing: Space.md) {
                        AppArtworkTile(artwork: AppArtwork(app: app), size: 96)
                        Text(verbatim: app.title)
                            .font(Typography.screenTitle.weight(.bold))
                            .multilineTextAlignment(.center)
                        Text(steps.isClosing ? .reachy("Closing") : .reachy("Opening on this device"))
                            .font(Typography.subtitle)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
            Section {
                ForEach(steps.rows) { row in
                    JSAppStepRow(row: row)
                        .listRowSeparator(.hidden)
                }
            } footer: {
                Text(steps.note)
            }
        }
        .formStyle(.grouped)
        .scrollBounceBehavior(.basedOnSize)
        .readablePage()
    }

    private func failed(_ text: JSAppFailureText) -> some View {
        ContentUnavailableView {
            Label {
                Text(text.title)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Tone.warning.style)
            }
        } description: {
            Text(verbatim: text.message)
            if showsDetails, let details = text.details {
                Text(verbatim: details)
                    .font(Typography.consoleLine)
                    .textSelection(.enabled)
            }
        } actions: {
            ReachyActionButton(.reachy("Try again")) { host.send(.tryAgain) }
            if text.details != nil, !showsDetails {
                Button(.reachy("Show details")) { showsDetails = true }
            }
        }
    }
}

extension JSAppEmbed.Theme {
    init(_ scheme: ColorScheme) {
        self = scheme == .dark ? .dark : .light
    }
}

/// The steps on screen, as a function of the visit's state.
struct JSAppVisitSteps: Equatable {
    enum Mark: Equatable {
        case done, current, waiting
    }

    struct Row: Identifiable, Equatable {
        let id: Int
        let title: LocalizedStringResource
        let mark: Mark
    }

    let rows: [Row]
    let note: LocalizedStringResource
    let isClosing: Bool

    init(_ state: JSAppVisit.State) {
        switch state.phase {
        case .leaving, .returning:
            isClosing = true
            let titles: [LocalizedStringResource] = [.reachy("Put Reachy to sleep")]
                + (state.isLent ? [.reachy("Connect Hey Reachy again")] : [])
            rows = Self.rows(titles, current: state.isReturning ? 1 : 0)
            note = .reachy("This takes a few seconds. Keep the app open.")
        default:
            isClosing = false
            let titles: [LocalizedStringResource] = (state.isLent ? [.reachy("Let go of Reachy")] : []) + [
                .reachy("Load the app"),
                .reachy("Reach Reachy"),
                .reachy("Open a session"),
                .reachy("Wake Reachy"),
            ]
            var current = 0
            if case let .open(page) = state.phase {
                current = page.step.rawValue + (state.isLent ? 1 : 0)
            }
            rows = Self.rows(titles, current: current)
            note = state.isLent
                ? .reachy(
                    // swiftlint:disable:next line_length
                    "The app needs Reachy to itself. Hey Reachy lets go of it now and takes it back when you close the app."
                )
                : .reachy("Reachy goes back to sleep when you close the app.")
        }
    }

    private static func rows(_ titles: [LocalizedStringResource], current: Int) -> [Row] {
        titles.enumerated().map { index, title in
            Row(id: index, title: title, mark: index < current ? .done : index == current ? .current : .waiting)
        }
    }
}

private extension JSAppVisit.State {
    var isReturning: Bool {
        if case .returning = phase {
            true
        } else {
            false
        }
    }
}

private struct JSAppStepRow: View {
    let row: JSAppVisitSteps.Row
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.reachyPreviewMode) private var previewMode

    var body: some View {
        Label {
            Text(row.title)
                .fontWeight(row.mark == .current ? .semibold : .regular)
                .foregroundStyle(row.mark == .waiting ? .secondary : .primary)
        } icon: {
            switch row.mark {
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
            case .current:
                Image(systemName: "circle.inset.filled")
                    .foregroundStyle(.tint)
                    .symbolEffect(.pulse, isActive: !reduceMotion && !previewMode)
            case .waiting:
                Image(systemName: "circle").foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(value)
    }

    private var value: Text {
        switch row.mark {
        case .done: Text(.reachy("Done"))
        case .current: Text(.reachy("In progress"))
        case .waiting: Text(verbatim: "")
        }
    }
}
