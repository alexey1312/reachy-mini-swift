import Foundation

/// Every decision the call framing makes, as a pure reducer — the one part of
/// the LiveCommunicationKit integration a test can hold, because the framework
/// itself cannot be stood up off a device (`RobotCallController` is the thin
/// adapter over it, untested by design the way `WebRTCDataChannel` is).
///
/// The model the user chose (issue #78): a call *starts* when the microphone is
/// unmuted — "call the robot" is literally what opening the camera tab and
/// unmuting is. Muting during a call does not end it (an ordinary in-call
/// mute); the call ends from an End button — the system UI's or the app's own,
/// which are one funnel — from the session becoming ineligible (robot asleep,
/// stream failed, viewport target gone), or from a manager reset. Passive
/// viewing is never a call.
///
/// The invariant every path holds: **the microphone is live only while a call
/// is active.** Each ending effect list carries `.applyMic(false)`. The one
/// deliberate exception is a start the *system* refused (`startFailed`): the
/// framing is garnish and the microphone is the meal, so the mic opens bare —
/// see that case for the reasoning.
struct CallLifecycle: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle
        /// A start was requested; the permission ask and the system's
        /// `StartConversationAction` round trip are in flight.
        case starting
        case active
    }

    private(set) var state: State = .idle

    /// The number of the current start, or of the last one. It counts from 1.
    ///
    /// **Each answer names the start that it belongs to.** The permission prompt, the
    /// system's start and the system's end all answer later, and a reset or a changed
    /// robot can end the start before the answer comes. Without the number, the answer
    /// to an old start opened the microphone or closed the call of the next one.
    private(set) var attempt = 0

    /// For an answer about a conversation that this app does not hold.
    static let unknownAttempt = 0

    /// Why a call ended without the user asking, in the vocabulary the system
    /// call UI understands.
    enum EndCause: Equatable, Sendable {
        /// The stream failed under the call.
        case failed
        /// The far side went away on its own terms — the robot slept, was
        /// disconnected, or the viewport target dissolved.
        case remoteEnded
    }

    enum Event: Equatable, Sendable {
        /// The mic button (or a redial) asked for the microphone.
        case unmuteTapped
        /// The mic button asked for silence.
        case muteTapped
        /// The permission ask came back granted.
        case micPermissionGranted(attempt: Int)
        /// The permission ask came back refused.
        case micPermissionDenied(attempt: Int)
        /// `ConversationManager.perform` threw before the system took the start.
        case startFailed(attempt: Int)
        /// The system delivered the `StartConversationAction` for us to do.
        case performedStart(attempt: Int)
        /// The system delivered a `MuteConversationAction` (its own UI and the
        /// in-app button arrive identically — one funnel).
        case performedMute(isMuted: Bool, attempt: Int)
        /// The red button beside the microphone, inside the app.
        case endTapped
        /// The system delivered an `EndConversationAction`.
        case performedEnd(attempt: Int)
        /// The system did not take the app's own `EndConversationAction`.
        case endRefused(attempt: Int)
        /// The session under the call went away: robot asleep, stream failed,
        /// or no viewport target left.
        case sessionBecameIneligible(EndCause)
        /// `conversationManagerDidReset` — everything is already torn down.
        case managerReset
    }

    /// What the adapter must now do, in order. Reporting is separate from
    /// fulfillment on purpose: fulfilling an `EndConversationAction` *is* the
    /// end signal, so `performedEnd` carries no `.reportEnded` — only endings
    /// the system did not initiate are reported.
    enum Effect: Equatable, Sendable {
        /// Hand audio-session ownership to the call (`MediaAudioSession`),
        /// before the start is fulfilled — the CallKit contract's ordering.
        case takeAudioOwnership
        /// Ask for the microphone permission. The answer comes back as
        /// `.micPermissionGranted` or `.micPermissionDenied`.
        case requestMicPermission
        /// Ask the system for the call (`StartConversationAction`).
        case requestStart
        /// Route an in-call mute change through the system so its UI stays in
        /// step (`MuteConversationAction`); the change lands via
        /// `performedMute`.
        case performMuteAction(isMuted: Bool)
        /// Route the in-app End through the system (`EndConversationAction`),
        /// so the button beside the microphone and the one on the Lock Screen
        /// are one funnel; the ending itself lands back via `performedEnd`.
        case performEndAction
        /// Actually flip the microphone track.
        case applyMic(Bool)
        /// Fulfill the system action currently being performed.
        case fulfillPendingAction
        /// Refuse the system action currently being performed.
        case failPendingAction
        /// Tell the system the outgoing conversation is on its way. Reported
        /// back-to-back with `.reportConnected`, legitimately: a call can only
        /// start from a stream already up (`CameraMicButton` is disabled until
        /// `.streaming`), so there is no connecting interval to wait out.
        case reportStartedConnecting
        case reportConnected
        case reportEnded(EndCause)
        /// Donate the start-call intent so Recents redial and Siri suggestions
        /// have something to hand back.
        case donate
    }

    mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .unmuteTapped: unmuteTapped()
        case .muteTapped: muteTapped()
        case .endTapped: endTapped()
        case let .sessionBecameIneligible(cause): becameIneligible(cause)
        case .managerReset: managerReset()
        default: handleAnswer(event)
        }
    }

    /// The events that answer something the app or the system asked for earlier.
    private mutating func handleAnswer(_ event: Event) -> [Effect] {
        switch event {
        case let .micPermissionGranted(attempt): isStarting(attempt) ? [.requestStart] : []
        case let .micPermissionDenied(attempt): startAbandoned(attempt)
        case let .startFailed(attempt): startFailed(attempt)
        case let .performedStart(attempt): performedStart(attempt)
        case let .performedMute(isMuted, attempt): performedMute(isMuted: isMuted, attempt)
        case let .performedEnd(attempt): performedEnd(attempt)
        case let .endRefused(attempt): attempt == self.attempt ? becameIneligible(.remoteEnded) : []
        default: []
        }
    }

    private func isStarting(_ attempt: Int) -> Bool {
        state == .starting && attempt == self.attempt
    }

    /// The permission was refused: the start never happened, nothing was
    /// reported, and the mic must stay shut — there is nothing to undo.
    private mutating func startAbandoned(_ attempt: Int) -> [Effect] {
        guard isStarting(attempt) else { return [] }
        state = .idle
        return []
    }

    /// The *system* refused or lost the start — `perform` threw, the action
    /// timed out, or no robot identity was known. Permission is already
    /// granted by the time a start can fail this way, so the microphone opens
    /// bare: the user asked to talk to the robot, and a button that silently
    /// does nothing because the call *framing* was refused is the bug this
    /// case exists to end (shipped once — the whole chain swallowed failures
    /// and the tap read as dead). The controller logs the reason; a later
    /// unmute simply tries the framing again.
    private mutating func startFailed(_ attempt: Int) -> [Effect] {
        guard isStarting(attempt) else { return [] }
        state = .idle
        return [.applyMic(true)]
    }

    private mutating func performedStart(_ attempt: Int) -> [Effect] {
        guard isStarting(attempt) else { return [.failPendingAction] }
        state = .active
        return [
            .takeAudioOwnership, .fulfillPendingAction, .applyMic(true),
            .reportStartedConnecting, .reportConnected, .donate,
        ]
    }

    private mutating func performedMute(isMuted: Bool, _ attempt: Int) -> [Effect] {
        guard state == .active, attempt == self.attempt else { return [.failPendingAction] }
        return [.applyMic(!isMuted), .fulfillPendingAction]
    }

    /// The app's own End. It asks the *system* rather than ending here, for the
    /// reason `muteTapped` does: the Lock Screen's button and this one must be
    /// one funnel, or the two UIs disagree about whether a call is up. The
    /// ending arrives back as `performedEnd`.
    ///
    /// `.starting` is refused rather than queued — there is no conversation for
    /// the system to end yet, and the button is not on screen in that phase
    /// (it is gated on `activeCall`, which fills at `.active`).
    private mutating func endTapped() -> [Effect] {
        guard state == .active else { return [] }
        return [.performEndAction]
    }

    /// `.starting` accepted too: the system can end a call it is still
    /// validating. An end for a conversation that this app does not hold is
    /// fulfilled, so that the system can close it, and touches nothing here.
    private mutating func performedEnd(_ attempt: Int) -> [Effect] {
        guard state != .idle, attempt == self.attempt else { return [.fulfillPendingAction] }
        state = .idle
        return [.applyMic(false), .fulfillPendingAction]
    }

    private mutating func becameIneligible(_ cause: EndCause) -> [Effect] {
        guard state != .idle else { return [] }
        state = .idle
        return [.applyMic(false), .reportEnded(cause)]
    }

    /// The reset already tore everything down system-side; only the microphone
    /// is left to close.
    private mutating func managerReset() -> [Effect] {
        guard state != .idle else { return [] }
        state = .idle
        return [.applyMic(false)]
    }

    private mutating func unmuteTapped() -> [Effect] {
        switch state {
        case .idle:
            state = .starting
            attempt += 1
            return [.requestMicPermission]
        case .starting:
            // Double tap while the round trip runs: one start is enough.
            return []
        case .active:
            return [.performMuteAction(isMuted: false)]
        }
    }

    private mutating func muteTapped() -> [Effect] {
        switch state {
        case .idle:
            // Defensive: a live mic with no call should not exist on iOS, but a
            // mute request must always be able to mute.
            return [.applyMic(false)]
        case .starting:
            // A bare microphone can be live here: the last start was refused, and this
            // one asks again. The mute gives the start up, and its answers are then
            // answers to an old attempt.
            state = .idle
            return [.applyMic(false)]
        case .active:
            return [.performMuteAction(isMuted: true)]
        }
    }
}
