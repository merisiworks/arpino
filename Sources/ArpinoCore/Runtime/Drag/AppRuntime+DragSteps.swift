import Foundation

// The steps of a drag: the button goes down, the pointer moves, the button goes up.
extension AppRuntime {
    // MARK: A drag with a mouse-button key

    /// The press or the release. The moves in between come from the ticks of Free Mode.
    func buttonDragStepLocked(_ session: OpenSession) -> FollowUp? {
        // This can also be a step of a session that has ended.
        if case .dragStep = pointerWork { return .wait }
        guard let drag = session.drag, let freeMode = session.freeMode else { return nil }
        if drag.step != nil { return .wait }
        if freeMode.keys.scrollDirection != nil {
            // Nobody can drag and scroll at the same time, so the mode closes. If the button's key is already up, only
            // the kernel knows whether the menu should explain that.
            if drag.releaseRequested { _ = safetyKernel.failOpenForKeyClashWhileReleaseOwed(session.token) }
            return cancelSessionLocked()
        }
        guard frameIsVisibleLocked, pointerWork == nil else { return .wait }
        let operation: PointerDragOperation
        if let owner = drag.owner {
            guard drag.releaseRequested else { return nil }
            operation = .release(owner: owner)
        } else {
            operation = .begin(button: drag.button, modifiers: drag.modifiers, place: drag.place)
        }
        if let step = sendDragStepLocked(operation, in: session) { return step }
        // The key is no longer down, but nobody has seen its release. That one or its time limit follows by itself.
        return drag.releaseRequested ? cancelSessionLocked() : .wait
    }

    private func buttonDragStepEndedLocked(
        _ session: OpenSession, _ drag: ButtonDrag, _ step: DragStep, _ answer: PointerDragAcknowledgement
    ) -> FollowUp? {
        guard let motion = session.freeMode?.motion else { return cancelSessionLocked() }
        switch answer.outcome {
        case .withheld:
            // A press that its key has refused waits for the release of that key.
            break
        case .held(let owner):
            drag.owner = owner
            drag.chosen = nil
            dropScrollKeysThatTheKernelDroppedLocked(session)
        case .moved:
            if case .move(_, _, let place) = answer.request.operation { motion.arrived(at: place) }
        case .released:
            session.drag = nil
            safetyKernel.endButtonDrag(for: session.token)
            motion.needsFrame = true
        case .rejected, .failedAndCleaned, .cleanupUncertain:
            return dragHasFailedLocked(session, step, answer)
        }
        // The overlay shows the keys that have changed during the step. If the button must go up, it does that first.
        return motion.needsFrame && session.drag?.releaseRequested != true ? nextFrameLocked(session) : nextStepLocked()
    }

    // MARK: Both kinds of drag

    func dragHasFailedLocked(
        _ session: OpenSession, _ step: DragStep, _ answer: PointerDragAcknowledgement
    ) -> FollowUp? {
        cancelSessionLocked(
            reason: answer.moveIsUncertain ? .dragIsUncertain : closingReasonLocked(step.permit.refusal, session))
    }

    /// Sends one step. Nil if a key that it depends on is no longer held.
    func sendDragStepLocked(
        _ operation: PointerDragOperation, in session: OpenSession, moving keys: HeldContributions = HeldContributions()
    ) -> FollowUp? {
        guard let drag = session.drag, let frame = visibleFrameLocked,
              case .held(let heldInput) = keysLocked(for: operation, in: session, moving: keys) else { return nil }
        // Every step carries the frame of the press.
        let generations = nextGenerationsLocked(session, frame: drag.owner?.generations.presentation ?? frame)
        let request = PointerDragRequest(session: session.token, generations: generations, operation: operation)
        let point: DesktopPoint? =
            if case .move(_, _, let target) = operation { target } else { session.keyDrag?.lastPoint }
        let chosen = operation.isPress ? drag.chosen : nil
        let step = DragStep(
            request: request,
            permit: makePermit(session, frame: frame, on: chosen?.target),
            heldInput: heldInput, point: point)
        drag.step = step
        pointerWork = .dragStep(request)
        session.freeMode?.motion?.stopTick()
        session.freeMode?.motion?.followsStep = true
        return FollowUp(work: [{ [self] in
            safetyKernel.performDrag(request, checks: step.permit.checks(heldInput)) { [weak self] answer in
                self?.dragStepEnded(step, answer)
            }
        }])
    }

    /// The keys that one step depends on: the one that holds the button, and those that move the pointer. A release
    /// depends on none.
    private func keysLocked(
        for operation: PointerDragOperation, in session: OpenSession, moving keys: HeldContributions
    ) -> NamedKeys {
        if operation.isRelease { return .held(nil) }
        var owner: HeldOwnerQuery?
        if let dragKey = session.keyDrag {
            // Once the drag key is up, the item still goes where the person has sent it.
            owner = dragKey.holdPress.map { .dragKey($0, mayBeUp: operation.isPress) }
        } else {
            guard let press = session.drag?.press else { return .notHeld }
            // The key can be up again before its click has begun, or before the item is where an arrow key has sent it.
            owner = .buttonKey(press, mayBeUp: operation.isPress || keys == HeldContributions())
        }
        return nameKeysLocked(session, owner: owner, motion: keys)
    }

    private func dragStepEnded(_ step: DragStep, _ answer: PointerDragAcknowledgement) {
        change {
            if pointerWork == .dragStep(step.request) { pointerWork = nil }
            if case .moved = answer.outcome, let place = step.point { pointerArrivedLocked(at: place) }
            guard let session = openSession else { return nil }
            // The step can belong to a session that has ended.
            guard let drag = session.drag, drag.step?.request == step.request else { return nextStepLocked() }
            drag.step = nil
            if let dragKey = session.keyDrag { return dragKeyStepEndedLocked(session, dragKey, drag, step, answer) }
            return buttonDragStepEndedLocked(session, drag, step, answer)
        }
        // The last check of the step can have read a key as up. Then the next check must come in time.
        armHeldKeyCheck(for: step.request.session)
    }

    /// The person has moved the mouse while Arpino moved an item. The kernel has ended the drag, and now the mode
    /// closes.
    func mouseTookOver(_ owner: PointerDragOwner) {
        change { openSession?.drag?.owner == owner ? cancelSessionLocked(reason: .dragEndedByMouse) : nil }
    }
}
