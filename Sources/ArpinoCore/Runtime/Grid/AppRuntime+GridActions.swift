import Foundation

// The keys that act in the grid: the confirm key, the keys that click directly, and the key that repeats the last
// click. All of them act at their release, on what they found at their press.
extension AppRuntime {
    // MARK: Changing the action

    /// Page Up, Page Down or V. What is chosen or suggested stays as it is. Once the key is down that will act, nothing
    /// changes any more.
    func changeActionLocked(_ event: GridEvent, _ session: OpenSession) -> FollowUp? {
        guard !clickIsDecidedLocked(session), session.grid.handle(event).accepted else { return nil }
        return nextFrameLocked(session)
    }

    // MARK: The confirm key and the click keys

    /// The key decides at once what its release will click: the control that is marked on screen, or else the exact
    /// spot of the keys so far. No search that is still running can change that.
    func clickKeyPressedLocked(_ press: ClickKeyPress, _ session: OpenSession) -> FollowUp? {
        guard session.geometryIsCurrent, session.pendingEffect == nil, !clickIsDecidedLocked(session),
              // While clicks are off, the key still shows the spot, but a suggestion stays as it is.
              session.environment.capability.clicksAreOn || !session.grid.isFinal else { return nil }
        let shownAction = actionLocked(session), isMarked = session.guidance?.marked != nil
        if isMarked {
            session.guidance?.press = press
        } else {
            retireGuidanceLocked(session)
            takeSpotLocked(for: press, session)
        }
        let hold = holdForLettersLocked(session)
        session.letterNudgeHold = hold
        session.lettersNudge = false
        // The mark of a control already says what its click does, unless this key does something else there.
        var followUp = isMarked && actionLocked(session) == shownAction ? FollowUp() : nextFrameLocked(session)
        if let hold { followUp.work.append { [self] in waitForLetters(hold) } }
        return followUp
    }

    /// The key will click the exact spot. The search that can have taken this spot has ended, so after Delete, the next
    /// letter counts.
    func takeSpotLocked(for press: ClickKeyPress, _ session: OpenSession) {
        if session.grid.isTaken { session.grid.reopen() }
        let before = session.grid
        session.grid.take()
        session.clickingKey = ClickingKey(
            key: press.key, action: (press.selection ?? session.grid.pointerSelection).action,
            modifiers: press.modifiers, gridBefore: before)
    }

    func clickKeyReleasedLocked(_ press: ClickKeyPress, _ session: OpenSession) -> FollowUp? {
        session.letterNudgeHold = nil
        session.lettersNudge = false
        if let guidance = session.guidance, guidance.press == press, let control = guidance.marked {
            let action = (press.selection ?? session.grid.pointerSelection).action
            session.guidance?.press = nil
            session.guidance?.phase = .acting(control, .click(action, press.modifiers))
            return nextStepLocked()
        }
        return clickingKeyReleasedLocked(press.key, session)
    }

    /// The key that will click the spot is up, so the click is certain. Nil if this is another key.
    func clickingKeyReleasedLocked(_ key: String, _ session: OpenSession) -> FollowUp? {
        guard let clicking = session.clickingKey, clicking.key == key, !clicking.isReleased else { return nil }
        guard session.environment.capability.clicksAreOn else {
            session.clickingKey = nil
            return nextFrameLocked(session)
        }
        session.clickingKey?.isReleased = true
        return nextStepLocked()
    }

    // MARK: The repeat key

    /// Shows the click that the release will repeat.
    func repeatKeyPressedLocked(_ session: OpenSession) -> FollowUp? {
        guard let click = session.lastClick, !session.grid.hasChoice else { return nil }
        session.repeatProposal = RepeatProposal(click: click)
        return nextFrameLocked(session)
    }

    func repeatKeyReleasedLocked(_ session: OpenSession) -> FollowUp? {
        session.repeatProposal?.isReleased = true
        return repeatClickLocked(session)
    }

    /// Repeats the click. Nil until the key is up and the overlay shows what it repeats.
    func repeatClickLocked(_ session: OpenSession) -> FollowUp? {
        guard let proposal = session.repeatProposal, proposal.isReleased, pointerWork == nil else { return nil }
        let point = session.geometry.desktopPoint(at: proposal.click.point)
        return sendLocked(
            PointerEffectPlan(proposal.click.action, at: point), then: .continueContinuousGridSession, in: session,
            modifiers: proposal.click.modifiers)
    }

    /// The name of the repeat key, once there is a click to repeat.
    func repeatKeyNameLocked(_ session: OpenSession) -> String? {
        guard session.lastClick != nil, session.repeatProposal == nil else { return nil }
        return KeyLegends.name(of: session.environment.settings.repeatKey)
    }
}
