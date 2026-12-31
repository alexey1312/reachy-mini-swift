import CoreGraphics

/// Whether the transcript follows its last line.
///
/// The distance to the end does not say who made it. A line that arrives puts the end
/// further away exactly as a reader does who scrolls up. So this compares two readings:
/// only the reader moves the list up, and only a line or the keyboard moves the end down.
struct TranscriptTail: Hashable {
    /// The scroll geometry, in points.
    struct Reading: Hashable {
        var offset: CGFloat
        /// With the inset below the last line, which the bar under the list covers.
        var contentHeight: CGFloat
        var containerHeight: CGFloat

        /// How much of the list is below the screen.
        var hidden: CGFloat {
            contentHeight - offset - containerHeight
        }

        var isAtEnd: Bool {
            hidden <= Self.tolerance
        }

        /// Half a row of slack, so an overscroll of one point is not a decision.
        private static let tolerance: CGFloat = 24
    }

    private(set) var isFollowing = true

    /// - Returns: whether the list must scroll to its end now.
    mutating func read(_ new: Reading, after old: Reading) -> Bool {
        let hasSameContainer = new.containerHeight == old.containerHeight
        let growth = new.contentHeight - old.contentHeight
        if new.isAtEnd {
            isFollowing = true
        } else if hasSameContainer, new.offset - old.offset < min(0, growth) {
            // Up by more than the rows above lost: a lazy stack measures its rows as they
            // appear, and a row that measures less pulls the offset up with no reader.
            isFollowing = false
        }
        // Also inside the slack: a line that wraps once more grows by less than that.
        return isFollowing && new.hidden > 0 && (growth > 0 || !hasSameContainer)
    }

    /// The reader asked for the last line.
    mutating func follow() {
        isFollowing = true
    }
}
