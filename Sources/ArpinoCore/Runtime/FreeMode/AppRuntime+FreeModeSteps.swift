import Foundation

// The steps of Free Mode: a move or a scroll at each tick of a timer, the lines that a scroll key scrolls at once, and
// clicks.
extension AppRuntime {
    /// The pointer goes where an arrow key has sent it. If a button key holds an item, the item goes there. The other
    /// keys wait for that.
    func goToGoalLocked(_ session: OpenSession) -> FollowUp? {
        guard let motion = session.freeMode?.motion, motion.hasGoal else { return nil }
        // Before the item can move, its button must be down.
        if let drag = session.drag, drag.owner == nil { return nil }
        guard frameIsVisibleLocked, pointerWork == nil else { return .wait }
        guard let goal = motion.goal else { return readPointerLocked(for: .arrowSteps, motion) }
        guard let owner = session.drag?.owner else {
            return sendLocked(.moveOnly(target: goal.place), then: .continueFreeModeSession, in: session)
        }
        // If the button's key was just read as up, its release or the time limit for that follows by itself.
        return sendDragStepLocked(.move(owner: owner, from: goal.start, target: goal.place), in: session) ?? .wait
    }

    func owedLinesLocked(_ session: OpenSession) -> FollowUp? {
        guard let motion = session.freeMode?.motion, !motion.owedLines.isEmpty else { return nil }
        guard frameIsVisibleLocked, pointerWork == nil else { return .wait }
        return readPointerLocked(for: .lines, motion)
    }

    func clickLocked(_ session: OpenSession) -> FollowUp? {
        guard let motion = session.freeMode?.motion, motion.clickWaits else { return nil }
        guard frameIsVisibleLocked, pointerWork == nil else { return .wait }
        return readPointerLocked(for: .click, motion)
    }

    // MARK: The timer

    func tickLocked(_ session: OpenSession) -> FollowUp? {
        guard let freeMode = session.freeMode, let motion = freeMode.motion, motion.tick == nil,
              frameIsVisibleLocked, pointerWork == nil,
              freeMode.keys.direction != nil || freeMode.keys.scrollDirection != nil else { return nil }
        let now = nowNanoseconds(), period = RuntimeFreeModeMotion.tickNanoseconds
        var start = now
        if let last = motion.lastTick, last <= now, now - last < period { start = last }
        motion.lastTick = nil
        motion.steps.begin(freeMode.keys, at: start, afterStep: motion.followsStep)
        motion.followsStep = false
        let tick = CancellableWork()
        motion.tick = tick
        return FollowUp(work: [{ [self] in
            tick.add(timers.steps.schedule(afterNanoseconds: start + period - now) { [weak self] in
                self?.tickFired(tick)
            })
        }])
    }

    private func tickFired(_ tick: CancellableWork) {
        guard let token = lock.withLock({ openSession.flatMap { $0.freeMode?.motion?.tick === tick ? $0.token : nil } })
        else { return }
        let check = checkHeldKeys(for: token)
        if safetyKernel.runtimeHeartbeatWatchdogTick() == .tripped { return runtimeHeartbeatWatchdogDidTrip() }
        change {
            // A key that turned out to be up has already begun the next tick.
            guard let session = openSession, let freeMode = session.freeMode, let motion = freeMode.motion,
                  motion.tick === tick else { return nil }
            motion.tick = nil
            let now = nowNanoseconds()
            if freeMode.limit.remaining(at: now) == 0 { return endSessionLocked() }
            guard check == .confirmed, frameIsVisibleLocked, pointerWork == nil else { return nextStepLocked() }
            motion.followsStep = true
            motion.lastTick = session.drag == nil ? now : nil
            if motion.steps.isScroll(freeMode.keys) {
                let pixels = motion.steps.scroll(freeMode.keys, at: now)
                return pixels.map { readPointerLocked(for: .scroll($0), motion) } ?? nextStepLocked()
            }
            let distance = motion.steps.move(freeMode.keys, at: now)
            return distance == .zero ? nextStepLocked() : readPointerLocked(for: .move(distance), motion)
        }
    }

    // MARK: One step

    private enum Step: Equatable {
        case arrowSteps
        case lines
        case click
        case scroll(PointerPixelScrollDelta)
        case move(FreeModeDistance)
    }

    /// Every step begins where the pointer is. If a key or the overlay changes while macOS is asked for that, the step
    /// is not made.
    private func readPointerLocked(for step: Step, _ motion: RuntimeFreeModeMotion) -> FollowUp {
        pointerWork = .read
        let keyChanges = motion.keyChanges, frame = visibleFrameLocked
        return FollowUp(work: [{ [self] in
            let point = pointerLocation()
            change {
                if pointerWork == .read { pointerWork = nil }
                guard let session = openSession, let freeMode = session.freeMode, freeMode.motion === motion,
                      pointerWork == nil, motion.keyChanges == keyChanges, let frame, visibleFrameLocked == frame
                else { return nextStepLocked() }
                if freeMode.limit.remaining(at: nowNanoseconds()) == 0 { return endSessionLocked() }
                // The person can take the pointer to another display with the mouse. Free Mode moves and scrolls only
                // on its own, but a click is made where the pointer is.
                guard let point else { return cancelSessionLocked() }
                guard step == .click || session.geometry.display.frame.contains(point)
                else { return cancelSessionLocked(reason: .pointerOnOtherDisplay) }
                return makeLocked(step, at: point, in: session, freeMode, motion)
            }
        }])
    }

    private func makeLocked(
        _ step: Step, at point: DesktopPoint, in session: OpenSession, _ freeMode: RuntimeFreeMode,
        _ motion: RuntimeFreeModeMotion
    ) -> FollowUp? {
        let keys = freeMode.keys
        switch step {
        case .arrowSteps:
            let place = session.geometry.display.frame.point(after: motion.owedSteps, from: point)
            motion.owedSteps.removeAll()
            // At the edge of the display, the pointer is there already.
            if place != point { motion.goal = .init(start: point, place: place) }
            return nextStepLocked()
        case .lines:
            guard let first = motion.owedLines.first else { return nextStepLocked() }
            // Fast taps of one key become one event, up to its limit.
            let lines = session.environment.settings.freeMode.scrollLines
            let limit = max(1, Int(PointerEffectPlan.longestScroll) / lines)
            let presses = motion.owedLines.prefix(limit).prefix { $0.direction == first.direction }.count
            motion.owedLines.removeFirst(presses)
            return sendLocked(
                .lineScrollOnly(PointerLineScrollDelta(first.direction, lines: presses * lines)),
                then: .continueFreeModeSession, in: session, routedAt: first.routedAt)
        case .scroll(let pixels):
            let held = HeldContributions(scrollDirections: keys.heldScrollDirections, speeds: keys.heldSpeedModifiers)
            guard case .held(let presses) = nameKeysLocked(session, motion: held) else { return nextStepLocked() }
            return sendLocked(.scrollOnly(pixels), then: .continueFreeModeSession, in: session, heldInput: presses)
        case .click:
            guard let click = motion.clickAndExit,
                  case .held(let keys?) = nameKeysLocked(session, owner: .buttonKey(click.press, mayBeUp: true))
            else { return cancelSessionLocked() }
            // The hand can have moved the mouse since the key came up. The click belongs where the pointer was then.
            let place = click.place ?? point
            return sendLocked(
                .click(at: place), in: session, modifiers: click.modifiers,
                on: click.chosen.flatMap { $0.isUnder(place) ? $0.target : nil }, heldInput: keys)
        case .move(let distance):
            return moveLocked(by: distance, from: point, in: session, keys, motion)
        }
    }

    /// Moves the pointer, or the item that a drag holds. Both stop at the edges of the display.
    private func moveLocked(
        by distance: FreeModeDistance, from point: DesktopPoint, in session: OpenSession, _ keys: FreeModeHeldKeys,
        _ motion: RuntimeFreeModeMotion
    ) -> FollowUp? {
        guard let target = motion.steps.target(from: point, by: distance, in: session.geometry.display.frame)
        else { return cancelSessionLocked() }
        guard target != point else {
            // Less than a whole point so far.
            motion.steps.confirmMove()
            return nextStepLocked()
        }
        let held = HeldContributions(directions: keys.heldDirections, speeds: keys.heldSpeedModifiers)
        if let owner = session.drag?.owner {
            return sendDragStepLocked(.move(owner: owner, from: point, target: target), in: session, moving: held)
                ?? nextStepLocked()
        }
        guard case .held(let presses) = nameKeysLocked(session, motion: held) else { return nextStepLocked() }
        return sendLocked(.moveOnly(target: target), then: .continueFreeModeSession, in: session, heldInput: presses)
    }

    /// A move or a scroll has ended. Free Mode goes on if it worked, or if only the keys refused it.
    func freeModeStepEndedLocked(
        _ session: OpenSession, _ effect: PendingEffect, _ answer: PointerEffectAcknowledgement
    ) -> FollowUp? {
        // Nil if the drag key and then G came during the step.
        let motion = session.freeMode?.motion
        if answer.outcome != .withheld {
            guard answer.outcome == .committed
            else { return cancelSessionLocked(reason: answer.closingReason) }
            // The person has steered or scrolled away from what was chosen before Free Mode. A key that was up again
            // before its step does not do that.
            session.freeMode?.chosen = nil
            if case .moveOnly(let place) = effect.request.plan { motion?.arrived(at: place) }
        }
        // A click belongs to the overlay on screen, so it goes before a new frame.
        if motion?.clickWaits == true { motion?.needsFrame = false }
        return motion?.needsFrame == true ? nextFrameLocked(session) : nextStepLocked()
    }
}
