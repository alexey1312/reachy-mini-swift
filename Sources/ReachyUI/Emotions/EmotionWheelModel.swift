import Foundation
import ReachyKit
import ReachyWidgetUI

/// The emotion wheel: Pollen's emotions library on eight families and three strengths.
///
/// A tap on a cell plays one of its moves at random, through the same move slot as
/// the Moves screen, so the same gate holds (`MovesModel.robotTakesAPlay`).
@MainActor
@Observable
final class EmotionWheelModel {
    typealias Read = @MainActor (RobotSession) async throws -> [String]
    typealias Play = @MainActor (RobotSession, String) async throws -> Void
    typealias Pick = @MainActor ([String]) -> String?

    /// Nil until the robot listed the library, or the disk cache had it.
    private(set) var grouping: EmotionCatalogue.Grouping?
    /// The move this screen asked for last. The robot may have finished it since:
    /// nothing reports the end of a move but the session's own poll.
    private(set) var lastPlayed: String?
    private(set) var startingMove = false
    private(set) var failure: String?

    private let read: Read
    private let play: Play
    private let pick: Pick

    /// Seeded from the disk cache the handshake warmed, for the reason `MovesModel`
    /// gives: a `.task` runs after the first frame.
    init(
        session: RobotSession? = nil,
        read: @escaping Read = { try await $0.moves(in: EmotionCatalogue.dataset) },
        play: @escaping Play = { try await $0.playMove(dataset: EmotionCatalogue.dataset, move: $1) },
        pick: @escaping Pick = { $0.randomElement() }
    ) {
        self.read = read
        self.play = play
        self.pick = pick
        if let cached = session?.cachedMoves(in: EmotionCatalogue.dataset) {
            grouping = Self.group(cached)
        }
    }

    var isLoading: Bool {
        grouping == nil && failure == nil
    }

    func playsAreEnabled(_ session: RobotSession) -> Bool {
        !startingMove && MovesModel.robotTakesAPlay(session)
    }

    func load(session: RobotSession) async {
        guard grouping == nil else { return }
        do {
            grouping = try await Self.group(read(session))
            failure = nil
        } catch {
            failure = RobotSession.message(for: error) ?? failure
        }
    }

    /// One move of the cell, at random. A cell with no moves on this robot plays nothing.
    func play(_ cell: EmotionCell, session: RobotSession) async {
        guard let move = pick(grouping?.moves(in: cell) ?? []) else { return }
        await play(move: move, session: session)
    }

    func play(move: String, session: RobotSession) async {
        guard playsAreEnabled(session) else { return }
        startingMove = true
        defer { startingMove = false }
        do {
            try await play(session, move)
            lastPlayed = move
            failure = nil
        } catch {
            failure = RobotSession.message(for: error) ?? failure
        }
    }

    func stop(session: RobotSession) async {
        let failures = await session.stopMove()
        failure = failures.isEmpty ? nil : failures.joined(separator: "\n")
    }

    /// `MoveLibrary.offered` first, so a withheld recording never reaches the wheel.
    private static func group(_ moves: [String]) -> EmotionCatalogue.Grouping {
        EmotionCatalogue.group(MoveLibrary.offered(moves, in: EmotionCatalogue.dataset))
    }
}

#if DEBUG
    extension EmotionWheelModel {
        static func preview(
            moves: [String]? = EmotionWheelModel.previewMoves,
            lastPlayed: String? = nil,
            failure: String? = nil
        ) -> EmotionWheelModel {
            let model = EmotionWheelModel(read: { _ in [] }, play: { _, _ in })
            model.grouping = moves.map(Self.group)
            model.lastPlayed = lastPlayed
            model.failure = failure
            return model
        }

        /// Pollen's library as listed on 2026-11-30: 85 recordings.
        static let previewMoves = """
        amazed1 anxiety1 attentive1 attentive2 boredom1 boredom2 calming1 cheerful1 come1 confused1 contempt1
        curious1 dance1 dance2 dance3 disgusted1 displeased1 displeased2 downcast1 dying1 electric1 enthusiastic1
        enthusiastic2 exhausted1 fear1 frustrated1 furious1 go_away1 grateful1 helpful1 helpful2 impatient1
        impatient2 incomprehensible2 indifferent1 inquiring1 inquiring2 inquiring3 irritated1 irritated2 laughing1
        laughing2 lonely1 lost1 loving1 mini-deep-sleep no1 no_excited1 no_sad1 oops1 oops2 proud1 proud2 proud3
        rage1 relief1 relief2 reprimand1 reprimand2 reprimand3 resigned1 sad1 sad2 scared1 serenity1 shy1 sleep1
        success1 success2 surprised1 surprised2 thoughtful1 thoughtful2 tired1 toc-toc-toc uncertain1
        uncomfortable1 understanding1 understanding2 waiting wake-mini-up welcoming1 welcoming2 yes1 yes_sad1
        """.split(whereSeparator: \.isWhitespace).map(String.init)
    }
#endif
