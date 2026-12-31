import ReachyDesign
import ReachyKit
import SwiftUI

/// The record, and the markers where it has holes in it.
///
/// A `ScrollView` over a `LazyVStack` rather than a `List`: there are no swipe actions,
/// no separators and no search, and the rows carry a layout of their own rather than
/// list-row insets. It also leaves `ScrollPosition` unambiguous, which the tail-following
/// below depends on.
struct ConversationTranscriptList: View {
    let entries: [TranscriptEntry]
    /// Drawn above the list when the conversation can no longer be reached. The record
    /// stays readable underneath — it cannot be fetched again from anywhere.
    let isFrozen: Bool

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var tail = TranscriptTail()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.lg) {
                if isFrozen {
                    frozenNotice
                }
                ForEach(entries) { entry in
                    TranscriptRow(entry: entry)
                        .transition(arrival)
                }
            }
            // On the newest row alone. A line that grows while it is heard keeps its row's
            // identity (`ConversationModel.append`), so only its words change.
            .animation(Motion.stateChange, value: entries.last?.id)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
        }
        .scrollPosition($position)
        // `ScrollPosition` + geometry rather than `LogConsoleScreen`'s zero-height
        // sentinel row: that one predates the iOS 18 floor and measures *row visibility*,
        // which fires during insertion and reports late.
        //
        // The geometry and not `entries` starts the scroll: here the new line is already
        // laid out, so the end it scrolls to is the real one.
        //
        // `visibleRect` and not `containerSize`: the face and the bar cover both ends of the
        // list. `containerSize` leaves both out, and `contentOffset` counts the face, so
        // their sum is short by its height. `visibleRect` goes under both (measured on
        // iOS 27.3), so the end is the last line plus the inset of the bar.
        .onScrollGeometryChange(for: TranscriptTail.Reading.self) { geometry in
            TranscriptTail.Reading(
                offset: geometry.visibleRect.minY,
                contentHeight: geometry.contentSize.height + geometry.contentInsets.bottom,
                containerHeight: geometry.visibleRect.height
            )
        } action: { old, new in
            guard tail.read(new, after: old) else { return }
            scrollToEnd()
        }
        .overlay(alignment: .bottom) {
            if !tail.isFollowing, !entries.isEmpty {
                jumpToLatest
            }
        }
    }

    private func scrollToEnd() {
        withAnimation { position.scrollTo(edge: .bottom) }
    }

    private var arrival: AnyTransition {
        reduceMotion ? .opacity : .offset(y: Metrics.arrivalOffset).combined(with: .opacity)
    }

    /// Said once, above the record, rather than repeated on every row.
    private var frozenNotice: some View {
        Text(.reachy("Read-only record"))
            .font(Typography.statusCompact)
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.bottom, Space.xs)
    }

    private var jumpToLatest: some View {
        Button {
            tail.follow()
            scrollToEnd()
        } label: {
            Label(.reachy("Jump to latest"), systemImage: "chevron.down")
                .font(Typography.status)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .padding(.bottom, Space.sm)
        .accessibilityLabel(.reachy("Jump to the latest message"))
    }

    private enum Metrics {
        /// How far below its place a new row starts.
        static let arrivalOffset: CGFloat = 8
    }
}

/// One utterance, or one marker.
///
/// **The speaker is carried by the caption word and its weight, and by nothing else** —
/// not by which side the row sits on, not by a colour, not by an avatar. Mirroring by
/// speaker is a chat convention that flips under a right-to-left language and says
/// nothing a screen reader cannot already read from the caption.
struct TranscriptRow: View {
    let entry: TranscriptEntry

    var body: some View {
        switch entry.kind {
        case .gap, .ended:
            marker
        case .typed:
            typed
        case .spoken:
            spoken
        }
    }

    private var spoken: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            caption
            Text(entry.text)
                .font(Typography.detail)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .contextMenu { copyLine }
    }

    /// Full width and filled, so it cannot be misread as a chat bubble — and a keyboard
    /// glyph, because this is the one row nobody said out loud.
    private var typed: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            HStack(spacing: Space.xs) {
                Image(systemName: "keyboard")
                    .font(Typography.statusCompact)
                    .accessibilityHidden(true)
                caption
            }
            Text(entry.text)
                .font(Typography.detail)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.md)
        .background(.fill.tertiary, in: .rect(cornerRadius: Metrics.typedCorner))
        .accessibilityElement(children: .combine)
        .contextMenu { copyLine }
    }

    /// A boundary of the record, drawn in the flow where the next utterance would have
    /// been — so it reads as the end of a list rather than as an interruption of one.
    /// No warning colour and no alert glyph: nothing is broken, the record simply stops.
    private var marker: some View {
        HStack(spacing: Space.md) {
            line
            Text(entry.text)
                .font(Typography.statusCompact)
                .foregroundStyle(.secondary)
                .fixedSize()
            line
        }
        .frame(maxWidth: .infinity)
    }

    private var line: some View {
        Rectangle()
            .fill(.separator)
            .frame(height: Metrics.hairline)
    }

    @ViewBuilder
    private var caption: some View {
        if let title = TranscriptRoleCaption.title(of: entry.kind) {
            Text(title)
                .font(Typography.statusCompact)
                .textCase(.uppercase)
                .foregroundStyle(isRobot ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        }
    }

    /// The robot's own words take the primary label and a person's take the secondary —
    /// weight is the whole of the distinction, which is what lets it survive a
    /// monochrome rendering and a screen reader alike.
    private var isRobot: Bool {
        entry.kind == .spoken(.assistant)
    }

    private var copyLine: some View {
        Button(.reachy("Copy line")) {
            Clipboard.copy(entry.text)
        }
    }

    private enum Metrics {
        static let typedCorner: CGFloat = 10
        static let hairline: CGFloat = 1
    }
}
