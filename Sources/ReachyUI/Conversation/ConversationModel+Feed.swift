import Foundation
import ReachyKit

/// The half of ``ConversationModel`` that listens, and the rules about what may be
/// concluded from what arrives.
///
/// A file of its own for the reason `RunningAppModel+Conversation.swift` was: the model
/// carries the state and the seams, and this carries the policy.
extension ConversationModel {
    /// Follows the app's own notifications until the key changes.
    ///
    /// The stream is the whole feed — turns, transcript and levels merged in arrival
    /// order, which is what keeps "the assistant is speaking" and the line it spoke from
    /// being reordered against each other.
    func observe(app: RobotApp?, session: RobotSession) async {
        guard let app else { return }
        guard let stream = try? events(session, app) else {
            phase = .unavailable(.noTransport)
            return
        }
        // Each opening owes one reading of the app's own record: the lines said before
        // this screen listened, and the lines said while the feed was down. The start
        // owes one too. The LAN socket says that it opened only with the app's first
        // frame, and a muted robot that says nothing sends no frame.
        // The same two moments owe one reading of the NFC reader, because the app announces
        // a hat only when it goes on or comes off.
        var backfill: Task<Void, Never>? = Task { await self.catchUp(app: app, session: session) }
        defer { backfill?.cancel() }
        for await event in stream {
            guard !Task.isCancelled else { return }
            receive(event)
            if event == .opened {
                backfill?.cancel()
                backfill = Task { await self.catchUp(app: app, session: session) }
            }
        }
    }

    /// Reads what the feed never repeats. The two readings run side by side, because each
    /// one can wait for an app that is not up yet.
    private func catchUp(app: RobotApp, session: RobotSession) async {
        async let history: Void = backfill(app: app, session: session)
        async let accessory: Void = accessories.load(
            app: app,
            session: session,
            retryInterval: configuration.retryInterval
        )
        _ = await (history, accessory)
    }

    /// Reads the lines the app recorded and merges them in.
    ///
    /// An app before 1.2.0 has no such method. A failure on the way (a timeout, a
    /// dropped socket, a relay that cannot reach the app yet) is tried again a few
    /// times, because the relay opens its feed only once and no later opening asks
    /// again. Other failures are silent: the feed itself reports that the conversation
    /// is out of reach.
    func backfill(app: RobotApp, session: RobotSession) async {
        for attempt in 1 ... Self.historyAttempts {
            // A reply can be older than a drop that came while it was on its way, so it
            // can fill only the gaps that were on screen when it was asked for.
            let gaps = Set(entries.filter { $0.kind == .gap }.map(\.id))
            do {
                let history = try await readHistory(session, app)
                guard !Task.isCancelled else { return }
                merge(history: history, filling: gaps)
                keepsHistory = true
                return
            } catch ConversationFailure.methodNotFound {
                keepsHistory = false
                return
            } catch {
                guard attempt < Self.historyAttempts, Self.isLostOnTheWay(error) else { return }
                do {
                    try await Task.sleep(for: configuration.retryInterval)
                } catch {
                    return
                }
            }
        }
    }

    /// How many times one opening asks for the record.
    static let historyAttempts = 5

    static func isLostOnTheWay(_ error: any Error) -> Bool {
        switch error as? ConversationFailure {
        case .timedOut?, .unreachable?, .rejected(_, .appUnavailable?, _)?: true
        default: false
        }
    }

    /// Puts each recorded line into the transcript once, in the app's order.
    ///
    /// A line is known by its ``TranscriptEntry/sequence``, which the live frame and the
    /// recorded line share. So a line that arrived live while the history was on its way
    /// is not drawn twice, and a line that Clear removed does not come back.
    ///
    /// The first reading holds what was said before this screen listened. So there, a
    /// line older than every numbered row on screen goes above all the rows on screen,
    /// also above a message typed while the reading was on its way. A typed row has no
    /// number to sort by.
    ///
    /// - Parameter gaps: the gap markers this reading can remove, which are the ones on
    ///   screen when it was asked for. Nil means every marker.
    func merge(history: [ConversationLine], filling gaps: Set<UUID>? = nil) {
        let recorded = history.compactMap { line in line.sequence.map { (sequence: $0, line: line) } }
        guard !recorded.isEmpty else { return }
        var merged = entries
        let known = Set(merged.compactMap(\.sequence))
        let olderThanScreen = keepsHistory == true ? nil : merged.compactMap(\.sequence).min() ?? .max
        var top = 0
        for (sequence, line) in recorded.sorted(by: { $0.sequence < $1.sequence }) {
            guard !known.contains(sequence), sequence > (clearedThrough ?? .min) else { continue }
            let index: Int
            if let olderThanScreen, sequence < olderThanScreen {
                index = top
                top += 1
            } else {
                index = Self.insertionIndex(for: sequence, in: merged)
            }
            merged.insert(TranscriptEntry(line), at: index)
        }
        merged = Self.withoutCutOffLines(merged)
        entries = Self.withoutFilledGaps(merged, recorded: Set(recorded.map(\.sequence)), among: gaps)
        trim()
    }

    /// Before the first numbered row said after the line. A line still being heard stays
    /// last, because the recorded line was said before it.
    static func insertionIndex(for sequence: Int, in entries: [TranscriptEntry]) -> Int {
        if let index = entries.firstIndex(where: { ($0.sequence ?? .min) > sequence }) {
            return index
        }
        if let last = entries.last, !last.isFinal {
            return entries.count - 1
        }
        return entries.count
    }

    /// Drops a row still being heard that is not the last row.
    ///
    /// Only the last row can be completed by a later frame. A row with rows after it was
    /// cut off, usually by a feed that dropped mid-sentence, and the app's record holds
    /// its final line. Kept, it would read as a second utterance beside that line.
    static func withoutCutOffLines(_ entries: [TranscriptEntry]) -> [TranscriptEntry] {
        let lastIndex = entries.count - 1
        return entries.enumerated().compactMap { index, entry in
            entry.isFinal || index == lastIndex ? entry : nil
        }
    }

    /// Drops a gap marker that the app's record has filled.
    ///
    /// The record is continuous, so when it holds the line before a marker, nothing
    /// final was lost there. A marker whose line before it left the record stays: the
    /// app keeps 200 events, and what fell out of that window is lost. A marker that is
    /// not among `gaps` stays too: it came after the record was read.
    static func withoutFilledGaps(
        _ entries: [TranscriptEntry],
        recorded: Set<Int>,
        among gaps: Set<UUID>? = nil
    ) -> [TranscriptEntry] {
        var lastSequence: Int?
        return entries.filter { entry in
            if let sequence = entry.sequence {
                lastSequence = sequence
            }
            guard case .gap = entry.kind, let lastSequence, gaps?.contains(entry.id) ?? true else { return true }
            return !recorded.contains(lastSequence)
        }
    }

    /// One frame from the app.
    func receive(_ event: ConversationEvent) {
        if hasEndedItself, event.isTurnOrLevel {
            // The app said it is ending, and a caption or a meter now would say otherwise.
            return
        }
        switch event {
        case let .turn(turn):
            self.turn = turn
            // A new turn makes the last sample meaningless — a meter frozen at the
            // volume of the previous speaker is worse than an empty one.
            level = nil
            settleLive()
        case let .transcript(line):
            append(line)
            settleLive()
        case let .level(sample):
            level = sample
        case .opened:
            endedItselfAt = nil
            settleLive()
        case .closed:
            noteFeedLost()
        case let .ended(reason):
            noteConversationEnded(reason: reason)
        case let .personality(name):
            announcedPersonality = name
        case let .accessory(accessory):
            accessories.receive(accessory)
        }
    }

    /// A frame arrived, so the conversation is reachable — whatever the last failed call
    /// suggested. This is the only thing that promotes a phase upward, and it is
    /// evidence rather than elapsed time.
    func settleLive() {
        // The frames an app sends while it winds down are not a conversation that works.
        guard phase != .live, !hasEndedItself else { return }
        // A configured backend is a separate question, and a frame does not answer it.
        // But a frame *is* the conversation working, so it outranks a stale reading.
        phase = .live
        preparingSince = nil
    }

    /// The feed stopped after having worked.
    ///
    /// Draws a gap rather than a verdict: a dropped socket is not evidence the app is
    /// gone, and the transport reconnects on its own. Only the relay's arriving
    /// `not_running` — or a status read that answered — may say more than this.
    func noteFeedLost() {
        guard phase == .live else { return }
        phase = .interrupted
        turn = nil
        level = nil
        appendGapIfMissing()
    }

    /// One gap per interruption. A second `closed` with nothing in between describes the
    /// same hole, and two markers would claim two.
    func appendGapIfMissing() {
        guard hasTranscript else { return }
        if case .gap = entries.last?.kind {
            return
        }
        if case .ended = entries.last?.kind {
            return
        }
        add(TranscriptEntry(kind: .gap, text: String(localized: .reachy("The feed stopped here."))))
    }

    /// Appends, or replaces the trailing non-final row of the same role.
    ///
    /// App 1.2.0 sends the user's words while they are spoken, each frame carrying the
    /// whole line so far. Appending those would draw a staircase of growing prefixes
    /// instead of a sentence being written.
    ///
    /// A numbered line that the transcript already knows is not new. The app's record can
    /// arrive before the live frame of the same line, and Clear can remove that line
    /// between the two. The row still being heard that the line completes goes too.
    func append(_ line: ConversationLine) {
        if let sequence = line.sequence, isKnown(sequence) {
            if let last = entries.last, last.isSuperseded(by: line) {
                entries.removeLast()
            }
            return
        }
        if let last = entries.last, last.isSuperseded(by: line) {
            entries[entries.count - 1] = TranscriptEntry(line, replacing: last)
            return
        }
        add(TranscriptEntry(line))
    }

    /// Whether the line with this number is on screen, or Clear removed it.
    private func isKnown(_ sequence: Int) -> Bool {
        sequence <= (clearedThrough ?? .min) || entries.contains { $0.sequence == sequence }
    }

    /// The client's own record of what it sent.
    ///
    /// A kind of its own rather than a `.spoken(.user)`, because nobody said it: the app
    /// injects the text as a user message and answers it, and the sent words never come
    /// back as a transcript line. Without this a send looks like it did nothing.
    func appendTyped(_ text: String) {
        add(TranscriptEntry(kind: .typed, text: text))
    }

    func add(_ entry: TranscriptEntry) {
        entries.append(entry)
        trim()
    }

    /// Drops the head past the cap, the shape `LogConsoleModel` uses.
    func trim() {
        guard entries.count > configuration.capacity else { return }
        entries.removeFirst(entries.count - configuration.capacity)
    }

    /// Remembers the last line it removed, so the app's own record of this run
    /// (`conversation.history`) does not put the cleared lines back.
    ///
    /// An app before 1.2.0 keeps no copy, which is why this asks first and why the
    /// confirmation names the count.
    func clear() {
        clearedThrough = entries.compactMap(\.sequence).max() ?? clearedThrough
        entries.removeAll()
    }
}

extension ConversationModel {
    /// A stable task identity for the one app whose own socket carries the conversation
    /// protocol. Nil tears the observer down while backgrounded and during process
    /// transitions.
    ///
    /// **It used to require a LAN address, and that is what #70 removed.** Daemon 1.10.0
    /// relays every non-`apps.*` frame to the running app's own `/rpc` and fans its
    /// notifications back, so the relay reaches the same conversation by a different
    /// road; `canControlConversation` is the question that answers, and it carries the
    /// version gate a bare `client is` cannot.
    ///
    /// The port is part of the identity — a poll that refreshes the app's metadata can
    /// name a port where the last one had only the fallback, and the observer has to
    /// redial rather than sit on a socket to nowhere. So is the transport, for the same
    /// reason: a session that moves between the LAN and the relay is no longer reaching
    /// the robot the way the open socket does.
    func streamKey(for status: RobotAppStatus?, session: RobotSession, active: Bool) -> String? {
        guard active,
              let status,
              status.state == .running,
              status.app.exposesConversationRPC,
              session.canControlConversation
        else { return nil }
        let port = status.app.customAppPort.map(String.init) ?? "default"
        return "\(status.app.id)@\(port)@\(session.isRemote ? "relay" : "lan")"
    }
}

private extension ConversationEvent {
    var isTurnOrLevel: Bool {
        switch self {
        case .turn, .level: true
        default: false
        }
    }
}
