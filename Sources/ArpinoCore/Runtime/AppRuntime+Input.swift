import Foundation

// Where every key arrives. The kernel decides what it means, and the open mode does it.
extension AppRuntime {
    /// Takes one key event and says who gets the key. The next event comes only after this returns.
    ///
    /// The kernel decides about the key, and the open mode does what it means, in one hold of the lock. So timers,
    /// searches and the pointer's queue cannot change anything in between.
    public func handleKey(_ event: KeyEvent) -> KeyRouting {
        if event.isFreshPress, event.leavesTheMode { personGoesElsewhere() }
        let (needsPointer, moves) = lock.withLock { (needsPointerLocked(event), movesSoFarLocked) }
        let pointer = needsPointer ? pointerLocation() : nil
        var routing = KeyRouting.passThrough
        change {
            let clickIsForgotten = event.isFreshPress && forgetHiddenPressLocked(event)
            let followUp = answerLocked(event, at: placeLocked(pointer, after: moves), &routing)
            // The overlay still shows that click.
            return followUp ?? (clickIsForgotten ? openSession.map { nextFrameLocked($0) } : nil)
        }
        return routing
    }

    private func answerLocked(_ event: KeyEvent, at place: KeyPlace, _ routing: inout KeyRouting) -> FollowUp? {
        if event.isFreshPress, event.physicalKey == GridKeys.cancel, !waiting.isEmpty {
            routing = safetyKernel.route(event)
            return cancelWaitingLocked()
        }
        let decision: KeyDecision
        switch turnLocked(of: event, at: place) {
        case .now: decision = safetyKernel.observeInput(event)
        case .forTheApp: decision = safetyKernel.letPass(event)
        case .later:
            routing = safetyKernel.route(event)
            // The key can be a part of a password, so it must not count later.
            return safetyKernel.typingIsProtected() ? cancelSessionLocked() : nil
        }
        routing = decision.routing
        if event.isFreshPress, routing == .passThrough { waiting.markOvertaken(by: .clickCancelledByKey) }
        return performLocked(event, decision, at: place)
    }

    // MARK: What a key does

    /// Does what a key means. `waitsFirst` is true for a key that had to wait: what it still has to wait for then comes
    /// before everything else that waits.
    func performLocked(
        _ event: KeyEvent, _ decision: KeyDecision, at place: KeyPlace, waitsFirst: Bool = false
    ) -> FollowUp? {
        switch decision.intent {
        case .openMode(let mode): return openingKeyPressedLocked(mode, at: place, waitsFirst: waitsFirst)
        case .cancel: return cancelSessionLocked()
        default: break
        }
        guard let session = openSession else { return nil }
        // The key can be a part of the password.
        if safetyKernel.typingIsProtected() { return cancelSessionLocked() }
        // Free Mode is over, only its timer has not come yet.
        if session.freeMode?.limit.remaining(at: nowNanoseconds()) == 0 { return endSessionLocked() }
        if event.isFreshPress {
            if decision.routing == .consume { session.isInUse = true }
            // The person has seen the reason. A key that has waited is older than that.
            if !waitsFirst { session.quickMode?.refusal = nil }
            // The person can see Free Mode now, or has moved the mouse away. So this key means the place of the
            // pointer, whatever is there.
            if let chosen = session.freeMode?.chosen {
                let wasSeen = !waitsFirst && chosen.wasSeen(at: nowNanoseconds())
                if wasSeen || place.point.map(chosen.isUnder) == false { session.freeMode?.chosen = nil }
            }
            if decision.routing == .passThrough, let end = takeClickBackLocked(session) { return end }
        }
        // The kernel follows the same rule for a move that it has already.
        if event.phase == .down { dropAutomaticMoveLocked(session) }

        if case .dragKeyPressed(let press) = decision.intent {
            return dragKeyPressedLocked(press, session, pointer: place.point)
        }
        if let key = FreeModeKeyChange(decision, event, at: place) { return changeFreeModeKeyLocked(key, session) }
        if let drag = session.keyDrag { return performInDragLocked(decision.intent, session, drag) }
        if case .nudge(let direction, let steps) = decision.intent, let freeMode = session.freeMode {
            return nudgeInFreeModeLocked(direction, steps: steps, session, freeMode, from: place)
        }
        // The mode closes with a click that is certain, so no key behind it opens another one.
        switch decision.intent {
        case .enterFreeMode where !clickWaitsLocked(session):
            return openingKeyPressedLocked(.free, at: place, waitsFirst: waitsFirst)
        case .returnToGridMode where session.freeMode?.motion?.clickWaits != true:
            return openingKeyPressedLocked(.grid, at: place, waitsFirst: waitsFirst)
        default:
            return session.quickMode == nil
                ? performInGridLocked(decision, session) : performInQuickModeLocked(decision, session)
        }
    }

    private func performInGridLocked(_ decision: KeyDecision, _ session: OpenSession) -> FollowUp? {
        // A click that the person has asked for comes first, however fast the next key is.
        if clickWaitsLocked(session) { return nil }
        if case .selectionKey = decision.intent { reopenCellLocked(session) }
        if decision.intent.asksForSomethingElse { retireCellSearchLocked(session) }
        return switch decision.intent {
        case .selectionKey(let key): gridKeyPressedLocked(key, session)
        case .selectionKeyRelease(let key):
            gridKeyReleasedLocked(key, session, moveRelease: decision.guidedMoveRelease)
        case .undo: undoLocked(session)
        case .nudge(let direction, let steps): nudgeLocked(direction, steps: steps, session)
        case .cycleAction: changeActionLocked(.cycleAction, session)
        case .cycleButton: changeActionLocked(.cycleButton, session)
        case .cycleClickCount: changeActionLocked(.cycleClickCount, session)
        case .toggleContinuousGrid: toggleContinuousGridLocked(session)
        case .displayCycle(let direction): cycleDisplayLocked(direction, session)

        // The keys that act
        case .clickKeyPressed(let press): clickKeyPressedLocked(press, session)
        case .clickKeyReleased(let press): clickKeyReleasedLocked(press, session)
        case .repeatKeyPressed: repeatKeyPressedLocked(session)
        case .repeatKeyReleased: repeatKeyReleasedLocked(session)

        // Guided
        case .assistQuery: assistKeyLocked(session)
        case .cycleGuidedCandidate(let reverse):
            // Tab can also be the repeat key. Guided finds nothing in Continuous Grid, so it never means both.
            (session.environment.settings.repeatKey == GridKeys.next ? repeatKeyPressedLocked(session) : nil)
                ?? cycleChoiceLocked(reverse: reverse, session)

        case .none, .cancel, .openMode, .nameKey, .enterFreeMode, .returnToGridMode, .dragKeyPressed,
             .dragKeyReleased, .freeModeDirection, .freeModeScrollDirection, .freeModeButton, .freeModeSpeed: nil
        }
    }

    private func performInQuickModeLocked(_ decision: KeyDecision, _ session: OpenSession) -> FollowUp? {
        switch decision.intent {
        case .selectionKey(let key): quickKeyPressedLocked(key, session)
        case .nameKey(let key, let modifiers): quickKeyPressedLocked(key, with: modifiers, session)
        case .undo: quickKeyPressedLocked(GridKeys.undo, session)
        case .cycleAction: cycleQuickActionLocked(.cycleAction, session)
        case .cycleButton: cycleQuickActionLocked(.cycleButton, session)
        case .cycleClickCount: cycleQuickActionLocked(.cycleClickCount, session)
        case .clickKeyPressed(let press): quickClickKeyPressedLocked(press, session)
        case .clickKeyReleased(let press): quickClickKeyReleasedLocked(press, session)
        default: nil
        }
    }

    // MARK: What a key ends

    /// A key goes to the app in front, so the person works there again. Nil if that takes nothing back.
    func takeClickBackLocked(_ session: OpenSession) -> FollowUp? {
        // As long as the key that would click is down, everybody sees what has closed the mode.
        keyWillClickLocked(session) && waiting.firstOlderRelease == nil
            ? cancelSessionLocked() : closeBeforeThePressLocked(session, reason: .clickCancelledByKey)
    }

    /// Closes a mode whose click or pickup has not begun, because nobody wants it any more. Only the kernel knows for
    /// certain whether the button is down already. Then the click or the drag goes on, and this returns nil.
    func closeBeforeThePressLocked(_ session: OpenSession, reason: ClosingReason) -> FollowUp? {
        guard keyWillClickLocked(session) || pressWaitsLocked(session) else { return nil }
        let request = session.pendingEffect?.request.generations ?? session.drag?.step?.request.generations
        guard safetyKernel.failOpen(unlessPressedBy: request?.request) else { return nil }
        return endSessionLocked(reason: reason)
    }

    /// A key is down whose release clicks, or picks up the item of the drag key.
    func keyWillClickLocked(_ session: OpenSession) -> Bool {
        session.guidance?.press != nil
            || session.quickMode?.clickingKey?.isReleased == false || session.clickingKey?.isReleased == false
            || session.repeatProposal?.isReleased == false
            || session.freeMode?.motion?.clickAndExit?.isReleased == false
            || session.keyDrag?.tap == .pickUp
    }

    /// This key was up before it went down now, although macOS did not say so. Nobody knows when that was, so its press
    /// before clicks nothing any more, and what was typed behind that click means nothing either. True if there was
    /// such a click.
    ///
    /// The last key of the grid can choose the same spot again. Then the click stays, and it follows this press.
    private func forgetHiddenPressLocked(_ event: KeyEvent) -> Bool {
        // Its release waits behind another key, so it is not hidden.
        guard let session = openSession, let keyMap, !waiting.owesRelease(of: event.physicalKey) else { return false }
        let key = event.physicalKey
        func isHidden(_ clicking: ClickingKey?) -> Bool { clicking?.key == key && clicking?.isReleased == false }
        let willRepeat = session.repeatProposal?.isReleased == false && key == session.environment.settings.repeatKey
        guard willRepeat || session.guidance?.press?.key == key || isHidden(session.clickingKey)
                || isHidden(session.quickMode?.clickingKey) else { return false }
        if waiting.isEmpty, isHidden(session.clickingKey), keyMap.chooses(event) { return false }
        if isHidden(session.clickingKey) { session.grid.reopen() }
        session.repeatProposal = nil
        session.guidance?.press = nil
        session.clickingKey = nil
        session.quickMode?.clickingKey = nil
        if !waiting.isEmpty { forgetTypingLocked() }
        return true
    }

    /// The control that was found in a chosen cell is only an offer. The next grid key goes back to the small grid and
    /// chooses the spot itself.
    private func reopenCellLocked(_ session: OpenSession) {
        guard session.guidance?.query.kind == .wholeCell, !clickIsDecidedLocked(session) else { return }
        _ = session.grid.handle(.undo)
        retireGuidanceLocked(session)
    }

    // MARK: Other events

    /// The person scrolls, so each place can show something else now. A click or a pickup that they have asked for is
    /// not made, unless its button is down already. Labels and suggestions can be found again, so their mode stays
    /// open.
    public func pageScrolled() {
        change {
            waiting.markOvertaken(by: .clickCancelledByScroll)
            guard let session = openSession else { return nil }
            if session.quickMode == nil, session.guidance == nil,
               let end = closeBeforeThePressLocked(session, reason: .clickCancelledByScroll) { return end }
            // What was chosen before Free Mode is not there any more.
            session.freeMode?.chosen = nil
            return pageMovesLocked(session)
        }
    }

    /// A password field has the keyboard now, so Arpino sees no key any more. Nobody could steer the open mode or close
    /// it with Escape, so it closes now. The app looks for that ten times a second, and a key that still comes looks
    /// too. The kernel opens no other mode until the password field is done.
    public func protectedInputDidBegin() { cancelSession() }

    /// Another app is in front now, and Arpino's own click has not brought it there. That ends a click whose button is
    /// not down yet, because it would land in the other app. A mode for a window follows that window.
    public func applicationFocusChanged() {
        change {
            // The search can find a window of the new app, and the person has typed for the one before.
            if windowSearch != nil, !waiting.isEmpty { forgetTypingLocked() }
            waiting.markOvertaken(by: .clickCancelledByAppChange)
            guard let session = openSession, session.window == nil else { return nil }
            return closeBeforeThePressLocked(session, reason: .clickCancelledByAppChange)
        }
    }
}

private extension KeyIntent {
    /// The person goes on without waiting for the search of the chosen cell.
    var asksForSomethingElse: Bool {
        switch self {
        case .selectionKey, .undo, .nudge, .assistQuery, .clickKeyPressed: true
        default: false
        }
    }
}

private extension FreeModeKeyChange {
    /// Nil if this is no key of Free Mode.
    init?(_ decision: KeyDecision, _ event: KeyEvent, at place: KeyPlace) {
        let key: FreeModeKey, isHeld: Bool
        switch decision.intent {
        case .freeModeDirection(let direction, let held): (key, isHeld) = (.direction(direction), held)
        case .freeModeScrollDirection(let direction, let held): (key, isHeld) = (.scroll(direction), held)
        case .freeModeSpeed(let speed, let held): (key, isHeld) = (.speed(speed), held)
        case .freeModeButton(let button, let held): (key, isHeld) = (.button(button), held)
        default: return nil
        }
        self.init(
            key: key, isHeld: isHeld, press: decision.heldPress, modifiers: event.modifiers,
            routedAt: decision.routedAt, place: place)
    }
}
