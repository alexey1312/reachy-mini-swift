import Foundation
import ReachyKit
@testable import ReachyUI
import ReachyWidgetUI
import Testing

/// The wheel's grouping of Pollen's emotions library, and the model that plays it.
@MainActor
@Suite("Emotion wheel", .timeLimit(.minutes(1)))
struct EmotionWheelTests {
    private static let library = EmotionWheelModel.previewMoves

    @Test("the dataset is the library the Moves screen offers")
    func namesAKnownLibrary() {
        #expect(MoveLibrary.named(EmotionCatalogue.dataset) != nil)
    }

    /// Every recording lands in exactly one place, and no stem in the table is dead.
    @Test("every move of the library is in one cell or among the gestures")
    func placesEveryMove() {
        let grouping = EmotionCatalogue.group(Self.library)

        let placed = grouping.cells.values.flatMap(\.self) + grouping.gestures
        #expect(placed.sorted() == Self.library.sorted())
        #expect(Set(placed).count == placed.count)
        let usedStems = Set(Self.library.map(EmotionCatalogue.stem(of:)))
        let deadStems = Set(EmotionCatalogue.table.keys).subtracting(usedStems)
        #expect(deadStems.isEmpty, "stems no recording has: \(deadStems.sorted())")
    }

    @Test("every cell of the wheel has a move on today's library")
    func fillsEveryCell() {
        let grouping = EmotionCatalogue.group(Self.library)

        for family in EmotionFamily.allCases {
            for intensity in EmotionIntensity.allCases {
                #expect(!grouping.moves(in: EmotionCell(family, intensity)).isEmpty, "\(family) \(intensity)")
            }
        }
    }

    @Test("a later recording joins its stem, and an unknown name is a gesture")
    func readsStems() {
        #expect(EmotionCatalogue.stem(of: "sad12") == "sad")
        #expect(EmotionCatalogue.stem(of: "mini-deep-sleep") == "mini-deep-sleep")
        #expect(EmotionCatalogue.cell(for: "sad3") == EmotionCell(.sadness, .medium))
        #expect(EmotionCatalogue.group(["moonwalk1"]).gestures == ["moonwalk1"])
    }

    @Test("a tap plays one move of the cell")
    func playsFromTheCell() async {
        var played: [String] = []
        let model = EmotionWheelModel(
            read: { _ in Self.library },
            play: { _, move in played.append(move) },
            pick: { $0.last }
        )
        let session = RobotSession.preview()
        await model.load(session: session)

        await model.play(EmotionCell(.anger, .strong), session: session)

        #expect(played == ["rage1"])
        #expect(model.lastPlayed == "rage1")
    }

    @Test("a sleeping robot is offered nothing to play")
    func asleepPlaysNothing() async {
        var played = 0
        let model = EmotionWheelModel(read: { _ in Self.library }, play: { _, _ in played += 1 })
        let session = RobotSession.preview(status: .preview(motorMode: .disabled))
        await model.load(session: session)

        #expect(!model.playsAreEnabled(session))
        await model.play(move: "yes1", session: session)

        #expect(played == 0)
    }

    @Test("a refused play is reported and names no move")
    func reportsARefusal() async {
        let model = EmotionWheelModel(
            read: { _ in Self.library },
            play: { _, _ in throw URLError(.badServerResponse) }
        )
        let session = RobotSession.preview()
        await model.load(session: session)

        await model.play(move: "yes1", session: session)

        #expect(model.failure != nil)
        #expect(model.lastPlayed == nil)
    }

    @Test("both screens refuse another play until the robot answers")
    func pendingPlayBlocksBothScreens() async {
        var resume: CheckedContinuation<Void, Never>?
        let client = MovesUIClient { move in
            if move == "yes1" {
                await withCheckedContinuation { resume = $0 }
            }
        }
        let session = RobotSession.preview(client: client)
        defer { session.disconnect() }
        let wheel = EmotionWheelModel()
        let moves = MovesModel()
        let first = Task { await wheel.play(move: "yes1", session: session) }
        await waitUntil("the robot receives the first play") { resume != nil }

        #expect(!moves.rowsAreEnabled(session))
        #expect(!EmotionWheelModel().playsAreEnabled(session))
        await moves.play("other", session: session)
        await #expect(throws: ReachyKitError.moveBusy) {
            try await session.playMove(dataset: EmotionCatalogue.dataset, move: "another")
        }
        #expect(client.played.isEmpty)

        resume?.resume()
        await first.value
        #expect(client.played.map(\.1) == ["yes1"])
        #expect(moves.rowsAreEnabled(session))
    }
}
