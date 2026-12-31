import CoreGraphics
import ReachyTestSupport
@testable import ReachyUI
import Testing

/// Walks the real `TranscriptTail` through each order of lines, scrolls, keyboard and reader.
///
/// `World` is written by hand from what the scroll view does. It holds what the code cannot
/// know: whether the reader left the end. The heights are small, so that the walk ends.
@Suite("Walk: the transcript and its reader")
struct TranscriptTailWalkTests {
    struct World: Hashable {
        var tail = TranscriptTail()
        var reading = TranscriptTail.Reading(offset: 100, contentHeight: 200, containerHeight: 100)
        /// Where the scroll that runs now stops. A later line does not move it.
        var target: CGFloat?
        var hasKeyboard = false
        /// The reader went up, further than the slack, and did not come back.
        var isReaderAway = false
        /// The reader left the last line partly covered, inside the slack or with a touch.
        var isReaderNear = false
        /// The list moved a reader who was away. It stays true, because it is the harm.
        var movedReader = false

        var end: CGFloat { reading.contentHeight - reading.containerHeight }
        var hidden: CGFloat { end - reading.offset }

        mutating func change(byReader: Bool = false, _ edit: (inout TranscriptTail.Reading) -> Void) {
            let old = reading
            edit(&reading)
            // Past the first line a drag springs back (a move of its own). Past the end it stops.
            reading.offset = min(reading.offset, end)
            if byReader {
                target = nil
                isReaderAway = !reading.isAtEnd
                isReaderNear = hidden > 0
            } else if reading.isAtEnd {
                isReaderAway = false
            }
            if hidden <= 0 { isReaderNear = false }
            // A scroll to the end only goes down, so it is over when the list is at its target.
            if let target, reading.offset >= target { self.target = nil }
            guard reading != old, tail.read(reading, after: old) else { return }
            if isReaderAway { movedReader = true }
            scrollToEnd()
        }

        mutating func scrollToEnd() {
            target = end
            isReaderNear = false
        }
    }

    /// The start and one line more. With the keyboard and a wrap the list gets to 320.
    private static let longest: CGFloat = 240

    private static func moves(from world: World) -> [(label: String, node: World)] {
        var moves: [(label: String, node: World)] = []
        func move(_ label: String, _ edit: (inout World) -> Void) {
            var next = world
            edit(&next)
            moves.append((label, next))
        }
        if world.reading.contentHeight < longest {
            move("a line arrives") { $0.change { $0.contentHeight += 40 } }
            move("the line wraps") { $0.change { $0.contentHeight += 20 } }
        }
        if world.reading.offset > 0 {
            move("a row above measures less") { $0.change { $0.contentHeight -= 10; $0.offset -= 10 } }
        }
        if world.hasKeyboard {
            move("the keyboard closes") { $0.hasKeyboard = false; $0.change { $0.contentHeight -= 60 } }
        } else {
            move("the keyboard opens") { $0.hasKeyboard = true; $0.change { $0.contentHeight += 60 } }
            move("the keyboard opens and the list moves with it") {
                $0.hasKeyboard = true
                $0.change { $0.contentHeight += 60; $0.offset += 60 }
            }
        }
        if world.reading.containerHeight == 100 {
            move("the window gets shorter") { $0.change { $0.containerHeight = 70 } }
            if world.reading.offset >= 30 {
                move("the device turns, and the wider rows are lower") {
                    $0.change { $0.containerHeight = 70; $0.contentHeight -= 20; $0.offset -= 30 }
                }
            }
        } else {
            move("the window gets taller") { $0.change { $0.containerHeight = 100 } }
        }
        if world.reading.offset < 0 {
            move("the list springs back to its first line") { $0.change { $0.offset = 0 } }
        }
        if let target = world.target {
            move("the scroll runs") { $0.change { $0.offset = min(target, $0.offset + 20) } }
            move("the scroll ends") { $0.target = nil; $0.change { $0.offset = target } }
            move("a touch stops the scroll") { $0.target = nil; $0.isReaderNear = $0.hidden > 0 }
        }
        if world.reading.offset >= 0 {
            move("the reader drags up a little") { $0.change(byReader: true) { $0.offset -= 10 } }
            move("the reader drags up") { $0.change(byReader: true) { $0.offset -= 40 } }
            move("the reader drags up and a row measures more") {
                $0.change(byReader: true) { $0.offset -= 40; $0.contentHeight += 10 }
            }
            move("the reader drags up and a row measures less") {
                $0.change(byReader: true) { $0.offset -= 40; $0.contentHeight -= 10 }
            }
        }
        move("the reader drags to the end") { $0.change(byReader: true) { $0.offset = .infinity } }
        if !world.tail.isFollowing {
            move("the reader taps the button") {
                $0.tail.follow()
                $0.isReaderAway = false
                $0.scrollToEnd()
            }
        }
        return moves.filter { (170 ... 320).contains($0.node.reading.contentHeight) }
    }

    @Test("no order of events hides the last line or moves a reader")
    func walk() {
        let report = Walker(
            moves: Self.moves,
            rules: [
                ("a reader who went up is not moved", { !$0.movedReader }),
                ("only the reader stops the following", { $0.tail.isFollowing || $0.isReaderAway }),
                ("the whole last line is on the screen when the scroll ends", {
                    $0.target != nil || $0.isReaderAway || $0.isReaderNear || $0.hidden <= 0
                }),
            ],
            goals: [
                ("the reader reads above the end while the list is longer", { $0.isReaderAway && $0.hidden > 100 }),
                ("the list followed to its longest", { !$0.isReaderAway && $0.hidden <= 0 && $0.end >= 160 }),
                ("a line arrived during a scroll", { ($0.target ?? .infinity) - $0.reading.offset >= 60 }),
            ]
        ).walk(from: World())

        #expect(report.rule == nil, "\(report.rule ?? ""): \(report.trace)")
        #expect(report.missedGoals.isEmpty, "not reached: \(report.missedGoals)")
        #expect(report.isComplete, "stopped at \(report.nodes) states")
        print("walk: \(report.nodes) states, depth \(report.depth)")
    }
}
