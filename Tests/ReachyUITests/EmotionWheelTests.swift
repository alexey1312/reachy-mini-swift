import Foundation
import ReachyKit
@testable import ReachyUI
import ReachyWidgetUI
import SwiftUI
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

    @Test("the wheel lights the sector of the emotion that plays, and nothing else")
    func playingSector() {
        typealias Playback = RobotSession.MovePlayback
        let emotions = EmotionCatalogue.dataset

        #expect(EmotionCatalogue.cell(playing: Playback.preview(move: "rage1", dataset: emotions))
            == EmotionCell(.anger, .strong))
        // A gesture has no sector.
        #expect(EmotionCatalogue.cell(playing: Playback.preview(move: "yes1", dataset: emotions)) == nil)
        // The same name in another library is another move.
        #expect(EmotionCatalogue.cell(playing: Playback.preview(move: "rage1")) == nil)
        // A move that this app did not start has no name.
        #expect(EmotionCatalogue.cell(playing: Playback.preview(uuid: "adopted")) == nil)
        #expect(EmotionCatalogue.cell(playing: nil) == nil)
    }

    @Test("the centre label fits inside the strongest ring")
    func centreLabelFits() throws {
        let side: CGFloat = 240
        let wheel = EmotionWheel(
            grouping: EmotionCatalogue.group([]), isEnabled: true,
            lastPlayed: "a_long_recording_name", play: { _ in }
        )
        let image = try #require(ImageRenderer(content: wheel.centre(side: side)).cgImage)
        let innerDiameter = side * EmotionWheel.sector(for: EmotionCell(.joy, .strong)).inner

        #expect(hypot(Double(image.width), Double(image.height)) <= innerDiameter)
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

    @Test("the wheel updates a cached library after a failed refresh")
    func refreshesCachedLibrary() async throws {
        let dataset = EmotionCatalogue.dataset
        let client = MovesUIClient(movesByDataset: [dataset: ["yes1"]])
        try await withWarmedSession(client: client) { session in
            _ = try await session.moves(in: dataset)
        } body: { session in
            let wheel = EmotionWheelModel(session: session)
            #expect(wheel.grouping?.gestures == ["yes1"])
            client.setDataset(dataset, failing: true)
            await wheel.load(session: session)
            #expect(wheel.grouping?.gestures == ["yes1"])
            #expect(wheel.loadFailure == nil)

            client.setDataset(dataset, failing: false)
            client.setMoves(["no1"], in: dataset)
            await wheel.load(session: session)
            #expect(wheel.grouping?.gestures == ["no1"])
            let calls = client.listCalls
            await wheel.load(session: session)
            #expect(client.listCalls == calls)
        }
    }

    @Test("a successful stop preserves a load failure until the retry succeeds")
    func retriesAfterStopping() async throws {
        var attempts = 0
        let model = EmotionWheelModel(read: { _ in
            attempts += 1
            if attempts == 1 {
                throw URLError(.timedOut)
            }
            return ["yes1"]
        })
        let session = RobotSession.preview(moveActivity: .playing(.preview(move: "dance")))
        defer { session.disconnect() }
        await model.load(session: session)
        let failure = try #require(model.loadFailure)

        await model.stop(session: session)
        #expect(!model.isLoading)
        #expect(model.loadFailure == failure)

        await model.load(session: session)
        #expect(model.grouping?.gestures == ["yes1"])
        #expect(model.loadFailure == nil)
        #expect(!model.isLoading)
    }
}
