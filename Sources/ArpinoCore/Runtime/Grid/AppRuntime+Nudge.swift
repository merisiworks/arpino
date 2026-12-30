import Foundation

// Nudge: the arrow keys move the chosen spot in small steps, and in Free Mode the pointer. While a click key is held in
// the grid, W, A, S and D can do it too.
extension AppRuntime {
    // MARK: Moving

    /// Moves the spot where a click key would click now. A suggested control is taken back: the person now says exactly
    /// where to act. If that control was marked, the steps begin there.
    func nudgeLocked(_ direction: Direction, steps: Int, _ session: OpenSession) -> FollowUp? {
        guard session.pendingEffect == nil, session.repeatProposal == nil else { return nil }
        let guidance = session.guidance
        retireGuidanceLocked(session)
        // The search has taken what was chosen by then. The letters after it still count.
        if guidance != nil, session.grid.isTaken { session.grid.reopen() }
        if let press = guidance?.press { takeSpotLocked(for: press, session) }
        let decision = session.grid.nudge(
            direction, by: session.environment.settings.nudge.points(in: steps), from: guidance?.marked?.target,
            in: session.geometry)
        return decision.accepted || guidance != nil ? nextFrameLocked(session) : nil
    }

    /// Moves the pointer in Free Mode, and with it the item that a button key holds. The next step begins where this
    /// one ends, so none is lost, however fast they come.
    func nudgeInFreeModeLocked(
        _ direction: Direction, steps: Int, _ session: OpenSession, _ freeMode: RuntimeFreeMode,
        from place: KeyPlace
    ) -> FollowUp? {
        freeMode.limit.renew(at: nowNanoseconds())
        // Nothing moves the pointer any more once Return is up, because its click follows.
        guard let motion = freeMode.motion, !motion.clickWaits else { return nil }
        let step = ArrowStep(direction: direction, points: session.environment.settings.nudge.points(in: steps))
        if !motion.owedSteps.isEmpty || motion.goal == nil && heldKeysMoveNowLocked(session) {
            motion.owedSteps.append(step)
        } else {
            let display = session.geometry.display.frame
            let before = goalIsReachedLocked(session, motion, at: place) ? nil : motion.goal
            // The hand can have moved the mouse since the step before, also to another display.
            guard let start = before?.place ?? place.point else { return cancelSessionLocked() }
            guard display.contains(start) else { return cancelSessionLocked(reason: .pointerOnOtherDisplay) }
            let end = display.point(after: [step], from: start)
            // The pointer is at the edge of the display.
            guard end != start else { return nil }
            motion.goal = .init(start: before?.start ?? start, place: end)
        }
        freeMode.origin = nil
        motion.keysChanged()
        return nextStepLocked()
    }

    /// Whether the arrow keys send the pointer no further than to where it was when this key came.
    func goalIsReachedLocked(_ session: OpenSession, _ motion: RuntimeFreeModeMotion, at place: KeyPlace) -> Bool {
        guard motion.owedSteps.isEmpty else { return false }
        guard let goal = motion.goal?.place else { return true }
        return place.isAfterTheMove && goal == session.pendingEffect?.request.plan.destination
    }

    /// A move that depends on held keys is on its way. If one of them comes up before macOS has the move, it is not
    /// made.
    func heldKeysMoveNowLocked(_ session: OpenSession) -> Bool {
        if let step = session.drag?.step { return step.point != nil && step.heldInput?.motion.isEmpty == false }
        guard let effect = session.pendingEffect else { return false }
        return effect.request.plan.place != nil && effect.heldInput?.motion.isEmpty == false
    }

    // MARK: W, A, S and D

    /// These letters choose in the grid. They nudge only if the click key stays down long enough.
    func holdForLettersLocked(_ session: OpenSession) -> LetterNudgeHold? {
        let settings = session.environment.settings.nudge
        guard settings.lettersAreOn else { return nil }
        return LetterNudgeHold(due: nowNanoseconds() + settings.holdNanoseconds)
    }

    func waitForLetters(_ hold: LetterNudgeHold) {
        let now = nowNanoseconds()
        timers.nudge.schedule(afterNanoseconds: hold.due > now ? hold.due - now : 0) { [weak self] in
            self?.letLettersNudge(hold)
        }
    }

    private func letLettersNudge(_ hold: LetterNudgeHold) {
        change {
            guard let session = openSession, session.letterNudgeHold === hold else { return nil }
            guard nowNanoseconds() >= hold.due else { return FollowUp(work: [{ [self] in waitForLetters(hold) }]) }
            session.letterNudgeHold = nil
            session.lettersNudge = safetyKernel.setLettersNudge(true)
            guard session.lettersNudge else { return nil }
            // The overlay says that the spot can move now. A marked control stays marked until the first step.
            guard session.guidance == nil, session.grid.beginNudge().accepted else { return nil }
            return nextFrameLocked(session)
        }
    }
}
