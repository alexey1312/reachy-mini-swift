import Foundation
@testable import ReachyUI
import Testing

/// Who moved the transcript: the reader, or a line that arrived.
@Suite("Transcript tail")
struct TranscriptTailTests {
    private typealias Reading = TranscriptTail.Reading

    private let atEnd = Reading(offset: 1000, contentHeight: 1600, containerHeight: 600)

    @Test("a line that arrives scrolls the list and does not stop the following")
    func followsANewLine() {
        var tail = TranscriptTail()
        var grown = atEnd
        grown.contentHeight += 110

        let scrollsForTheLine = tail.read(grown, after: atEnd)
        #expect(scrollsForTheLine)
        #expect(tail.isFollowing)
    }

    /// The bug: the second line arrived while the scroll for the first one still ran,
    /// and the list took the distance to the end for a decision of the reader.
    @Test("a line that arrives during the scroll for the line before it is followed too")
    func followsALineDuringTheScroll() {
        var tail = TranscriptTail()
        let first = Reading(offset: 1000, contentHeight: 1710, containerHeight: 600)
        let halfway = Reading(offset: 1050, contentHeight: 1710, containerHeight: 600)
        let second = Reading(offset: 1050, contentHeight: 1820, containerHeight: 600)

        let scrollsForTheFirst = tail.read(first, after: atEnd)
        #expect(scrollsForTheFirst)
        let scrollsHalfway = tail.read(halfway, after: first)
        #expect(!scrollsHalfway)
        #expect(tail.isFollowing)
        let scrollsForTheSecond = tail.read(second, after: halfway)
        #expect(scrollsForTheSecond)
        #expect(tail.isFollowing)
    }

    @Test("the keyboard makes the list shorter, and the last line stays in view")
    func followsAShorterContainer() {
        var tail = TranscriptTail()
        var short = atEnd
        short.containerHeight -= 320

        let scrolls = tail.read(short, after: atEnd)
        #expect(scrolls)
        #expect(tail.isFollowing)
    }

    @Test("a reader who scrolls up is not moved by the next line")
    func leavesAReaderAlone() {
        var tail = TranscriptTail()
        let up = Reading(offset: 700, contentHeight: 1600, containerHeight: 600)
        let grown = Reading(offset: 700, contentHeight: 1710, containerHeight: 600)

        let scrollsAtTheDrag = tail.read(up, after: atEnd)
        #expect(!scrollsAtTheDrag)
        #expect(!tail.isFollowing)
        let scrollsForTheLine = tail.read(grown, after: up)
        #expect(!scrollsForTheLine)
        #expect(!tail.isFollowing)
    }

    /// A lazy stack measures its rows as they appear, so its height can grow in the
    /// same frame in which the reader drags the list.
    @Test("a scroll up counts also when the measured height grows with it")
    func leavesAReaderAloneWhileRowsAreMeasured() {
        var tail = TranscriptTail()
        let up = Reading(offset: 940, contentHeight: 1630, containerHeight: 600)

        let scrollsAtTheDrag = tail.read(up, after: atEnd)
        #expect(!scrollsAtTheDrag)
        #expect(!tail.isFollowing)
    }

    @Test("a return to the end starts the following again")
    func followsAgainAtTheEnd() {
        var tail = TranscriptTail()
        let up = Reading(offset: 700, contentHeight: 1600, containerHeight: 600)
        _ = tail.read(up, after: atEnd)

        let scrollsAtTheEnd = tail.read(atEnd, after: up)
        #expect(!scrollsAtTheEnd)
        #expect(tail.isFollowing)
    }

    @Test("the button starts the following again before the list reaches the end")
    func followsAfterTheButton() {
        var tail = TranscriptTail()
        let up = Reading(offset: 700, contentHeight: 1600, containerHeight: 600)
        _ = tail.read(up, after: atEnd)
        tail.follow()

        #expect(tail.isFollowing)
    }

    @Test("a small move at the end is not a decision to leave it")
    func toleratesASmallMove() {
        var tail = TranscriptTail()
        var nudged = atEnd
        nudged.offset -= 10

        let scrolls = tail.read(nudged, after: atEnd)
        #expect(!scrolls)
        #expect(tail.isFollowing)
    }

    /// A line that wraps once more grows by less than the slack. Found by the walk.
    @Test("a line that wraps once more is not left under the bar")
    func followsOneMoreWrap() {
        var tail = TranscriptTail()
        var wrapped = atEnd
        wrapped.contentHeight += 20

        let scrolls = tail.read(wrapped, after: atEnd)
        #expect(scrolls)
    }
}
