import ReachyKit

extension JSAppVisit {
    static func update(_ state: inout State, _ event: Event) -> [Effect] {
        switch event {
        case let .open(app):
            open(app, &state)
        case .stopRunningApp, .keepRunningApp:
            answerQuestion(stops: event == .stopRunningApp, &state)
        case .close:
            close(&state)
        case .tryAgain:
            tryAgain(&state)
        case .dismissFailure:
            dismissFailure(&state)
        case let .prepared(ticket, _), let .checked(ticket, _), let .stopped(ticket, _), let .robotFree(ticket, _),
             let .returned(ticket, _), let .deadlinePassed(ticket):
            ticket == state.ticket ? answer(event, &state) : []
        case let .page(id, event):
            hear(event, from: id, &state)
        case .signedOut:
            signOut(&state)
        case .robotLost:
            loseRobot(&state)
        case let .background(isInBackground):
            setBackground(isInBackground, &state)
        }
    }
}

// MARK: - The reader

private extension JSAppVisit {
    static func open(_ app: JSApp, _ state: inout State) -> [Effect] {
        switch state.phase {
        case .idle, .refused: break
        default: return []
        }
        state.app = app
        return prepare(app, &state)
    }

    static func tryAgain(_ state: inout State) -> [Effect] {
        guard case .failed = state.phase, let app = state.app else { return [] }
        return prepare(app, &state)
    }

    static func prepare(_ app: JSApp, _ state: inout State) -> [Effect] {
        state.phase = .preparing
        state.wasLive = false
        return [.prepare(app, ticket: next(&state))]
    }

    static func answerQuestion(stops: Bool, _ state: inout State) -> [Effect] {
        guard case let .asking(running) = state.phase else { return [] }
        guard stops else { return end(&state) }
        state.phase = .stopping
        return [.stop(name: running.name, ticket: next(&state))]
    }

    static func dismissFailure(_ state: inout State) -> [Effect] {
        switch state.phase {
        case .refused, .failed: end(&state)
        default: []
        }
    }

    static func close(_ state: inout State) -> [Effect] {
        switch state.phase {
        case .idle, .leaving, .returning:
            []
        case .preparing, .checking, .asking, .stopping, .refused, .failed:
            end(&state)
        case .lending:
            takeBack(.closed, &state)
        case let .open(page):
            leave(page, .closed, asks: true, &state)
        }
    }
}

// MARK: - Answers

private extension JSAppVisit {
    /// The ticket is the newest one, so the answer belongs to the phase. An answer of
    /// another kind cannot carry it, and is ignored all the same.
    static func answer(_ event: Event, _ state: inout State) -> [Effect] {
        switch (state.phase, event) {
        case let (.preparing, .prepared(_, answer)):
            return proceed(after: answer, &state) { state in
                state.phase = .checking
                return [.check(ticket: next(&state))]
            }
        case let (.checking, .checked(_, check)):
            return decide(check, &state)
        case let (.stopping, .stopped(_, answer)):
            // Read again rather than trusted: another app can have started since.
            return proceed(after: answer, &state) { state in
                state.phase = .checking
                return [.check(ticket: next(&state))]
            }
        case let (.lending, .robotFree(_, isFree)):
            return isFree ? showPage(&state) : takeBack(.failed(.robotBusy), &state)
        case let (.open(page), .deadlinePassed):
            // The system stopped this clock with the app. The page gets its time again.
            guard !state.isInBackground else {
                return [.startDeadline(.opening, ticket: next(&state))]
            }
            return leave(page, .failed(.timedOut), asks: true, &state)
        case let (.leaving(_, ending), .deadlinePassed):
            return pageIsGone(ending, &state)
        case let (.returning(ending), .returned(_, isConnected)):
            state.isLent = false
            // With no connection the gate is on screen, and it says why.
            return isConnected ? settle(ending, &state) : end(&state)
        default:
            return []
        }
    }

    static func proceed(
        after answer: Answer,
        _ state: inout State,
        _ work: (inout State) -> [Effect]
    ) -> [Effect] {
        switch answer {
        case .done: work(&state)
        case .cancelled: end(&state)
        case let .failed(message): refuse(.message(message), &state)
        }
    }

    static func decide(_ check: Check, _ state: inout State) -> [Effect] {
        switch check {
        case let .free(isRelayed):
            state.isCovered = true
            guard isRelayed else { return showPage(&state) }
            state.phase = .lending
            state.isLent = true
            return [.lend(ticket: next(&state))]
        case let .running(running):
            state.phase = .asking(running)
            // Nothing is under way while the reader decides.
            _ = next(&state)
            return []
        case .stopping:
            state.phase = .stopping
            return [.stop(name: nil, ticket: next(&state))]
        case .cancelled:
            return end(&state)
        case let .failed(message):
            return refuse(.message(message), &state)
        }
    }
}

// MARK: - The page

private extension JSAppVisit {
    static func showPage(_ state: inout State) -> [Effect] {
        guard let app = state.app else { return end(&state) }
        let ticket = next(&state)
        state.phase = .open(Page(id: ticket))
        return [.showPage(app, id: ticket), .startDeadline(.opening, ticket: ticket)]
    }

    static func hear(_ event: PageEvent, from id: Int, _ state: inout State) -> [Effect] {
        switch state.phase {
        case let .open(page) where page.id == id:
            hear(event, page, &state)
        case let .leaving(page, ending) where page == id:
            // While it leaves, a page can only finish. A late `live` from a reconnect
            // must not open an app that the reader closed.
            switch event {
            case .left, .died: pageIsGone(ending, &state)
            default: []
            }
        default:
            []
        }
    }

    static func hear(_ event: PageEvent, _ page: Page, _ state: inout State) -> [Effect] {
        switch event {
        case let .step(step):
            guard step != page.step else { return [] }
            var page = page
            page.step = step
            page.mayHoldRobot = page.mayHoldRobot || step != .load
            state.wasLive = state.wasLive || step == .live
            state.phase = .open(page)
            let ticket = next(&state)
            return step == .live ? [] : [.startDeadline(.opening, ticket: ticket)]
        case .leaving:
            return leave(page, .closed, asks: false, &state)
        case .left:
            return pageIsGone(.closed, &state)
        case .closeRequested:
            return leave(page, .closed, asks: true, &state)
        case let .failed(message):
            return leave(page, .failed(.page(message)), asks: true, &state)
        case let .died(message):
            return pageIsGone(.failed(.message(message)), &state)
        }
    }

    /// **The wait is for the robot, not for the page.** The page puts the robot to
    /// sleep and stops its session. A page torn down first would leave that session to
    /// time out at central, and the head where the app left it. A page that never
    /// started to reach the robot has nothing to put down.
    static func leave(_ page: Page, _ ending: Ending, asks: Bool, _ state: inout State) -> [Effect] {
        guard page.mayHoldRobot else { return pageIsGone(ending, &state) }
        state.phase = .leaving(page: page.id, ending)
        let deadline = Effect.startDeadline(.leaving, ticket: next(&state))
        return asks ? [.askPageToLeave(id: page.id), deadline] : [deadline]
    }

    static func pageIsGone(_ ending: Ending, _ state: inout State) -> [Effect] {
        [.dropPage] + (state.isLent ? takeBack(ending, &state) : settle(ending, &state))
    }
}

// MARK: - The way back

private extension JSAppVisit {
    static func takeBack(_ ending: Ending, _ state: inout State) -> [Effect] {
        state.phase = .returning(ending)
        return [.takeBack(ticket: next(&state))]
    }

    static func settle(_ ending: Ending, _ state: inout State) -> [Effect] {
        switch ending {
        case .closed:
            return end(&state)
        case let .failed(failure):
            state.phase = .failed(failure)
            _ = next(&state)
            return []
        }
    }

    /// Nothing was lent. Over the list this is an alert, and in the cover of a second
    /// try it is the same failure screen as before.
    static func refuse(_ failure: Failure, _ state: inout State) -> [Effect] {
        state.phase = state.isCovered ? .failed(failure) : .refused(failure)
        _ = next(&state)
        return []
    }

    static func end(_ state: inout State) -> [Effect] {
        state.phase = .idle
        state.app = nil
        state.isCovered = false
        state.wasLive = false
        _ = next(&state)
        return []
    }

    static func next(_ state: inout State) -> Int {
        state.ticket += 1
        return state.ticket
    }
}

// MARK: - The app around the visit

private extension JSAppVisit {
    /// The page holds a sign-in of the account that just left, so it closes. Over the
    /// relay the way back then finds no account, and the gate is what the reader gets.
    static func signOut(_ state: inout State) -> [Effect] {
        close(&state) + [.forgetSignIn]
    }

    /// Before the robot is lent, the whole visit is about a robot that is gone, and a
    /// failure on screen hides the gate that the reader needs. While a page is up it
    /// does not matter: the page has a session of its own, and the way back answers for
    /// the phase.
    static func loseRobot(_ state: inout State) -> [Effect] {
        switch state.phase {
        case .preparing, .checking, .asking, .stopping, .refused, .failed: end(&state)
        default: []
        }
    }

    static func setBackground(_ isInBackground: Bool, _ state: inout State) -> [Effect] {
        state.isInBackground = isInBackground
        return []
    }
}
