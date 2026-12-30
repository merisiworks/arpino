import Foundation

// Drags: one held button that belongs to one owner until it is released.
//
// A drag begins with a held mouse-button key of Free Mode, or with the drag key. The drag key first moves the pointer
// to the item, so the kernel lets one press of it do exactly one such move and then one down.
extension SafetyKernel {
    // MARK: Before a drag

    func beginButtonDrag(_ press: HeldPress, for session: SessionToken) -> Bool {
        lock.withLock {
            guard acceptedSession == session else { return false }
            buttonKeyDrag = ButtonKeyDrag(press: press)
            // The press can have waited for the click before it. Then a scroll key can have gone down meanwhile.
            guard let clash = pointerButtonMeetsScrollLocked() else { return true }
            failOpenForKeyClashLocked(clash, session: session)
            return false
        }
    }

    func endButtonDrag(for session: SessionToken) {
        lock.withLock {
            guard acceptedSession == session, let press = buttonKeyDrag?.press else { return }
            heldPressLedger.forgetReleases(upTo: press)
            buttonKeyDrag = nil
        }
    }

    func prepareKeyDrag(_ press: DragKeyPress) -> Bool {
        lock.withLock {
            // Free Mode cannot scroll and drag at once.
            guard acceptedSession == press.session, dragLifecycle == nil, onlyAStepIsArmedLocked, hasPermission(),
                  !(freeModeInputActive && effectiveScrollVector != nil) else { return false }
            // Scroll keys that are still held, such as two that cancel each other, do nothing until they are pressed
            // again. Otherwise the release of one could give the other a direction, and that would drop the item.
            heldScrollKeys.removeAll(keepingCapacity: true)
            heldNudgeKeys.removeAll(keepingCapacity: true)
            keyDragSession = press.session
            return true
        }
    }

    /// A step of Free Mode, or the move to a found control, may still end while a drag with the drag key begins. The
    /// move to the item waits for it, because only one effect can be armed at a time.
    private var onlyAStepIsArmedLocked: Bool {
        switch armedPointerEffect?.completionPolicy {
        case nil, .continueFreeModeSession, .continueGuidedSelection: true
        case .endSession, .continueQuickSession, .continueContinuousGridSession, .continueDragPickup, .openFreeMode:
            false
        }
    }

    /// Changes what the next keys of the drag mean. The keys that are held now mean nothing any more, so a step that
    /// they have asked for is left out if macOS does not have it yet.
    func setKeyDragSteering(free: Bool, session: SessionToken) -> Bool {
        lock.withLock {
            guard keyDragSession == session else { return false }
            freeModeInputActive = free
            heldNudgeKeys.removeAll()
            heldDirectionKeys.removeAll()
            heldSpeedKeys.removeAll()
            return true
        }
    }

    // MARK: Admitting a step

    func performDrag(
        _ request: PointerDragRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerDragAcknowledgement) -> Void
    ) {
        let admitted = lock.withLock {
            Result { () throws(PointerEffectRejection) in
                try admitDragStepLocked(request, checks: checks, completion: completion)
            }
        }
        switch admitted {
        case .success(let step):
            pointerOutputQueue.async { [self] in runDragStep(step) }
        case .failure(let reason):
            let refusal = PointerDragAcknowledgement(request: request, outcome: .rejected(reason))
            pointerAcknowledgementQueue.async { completion(refusal) }
        }
    }

    private func admitDragStepLocked(
        _ request: PointerDragRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerDragAcknowledgement) -> Void
    ) throws(PointerEffectRejection) -> KernelDragStep {
        guard dragStepInFlight == nil, armedPointerEffect == nil,
              request.generations.request > highestArmedPointerRequestGeneration else { throw .invalidRequest }
        let owner: PointerDragOwner
        var start: DesktopPoint?
        switch request.operation {
        case .begin(let button, let modifiers, let wanted):
            guard dragLifecycle == nil, pressedButton == nil, wanted?.isFinite != false
            else { throw .invalidRequest }
            if keyDragSession == nil {
                guard freeModeInputActive else { throw .invalidRequest }
                start = wanted
            } else {
                // The button may go down only where the move to the item has put the pointer.
                guard button == .primary, let pickupLocation else { throw .invalidRequest }
                start = pickupLocation
            }
            owner = PointerDragOwner(
                session: request.session, button: button, modifiers: modifiers, isPickup: keyDragSession != nil,
                generations: request.generations)
        case .move(let holder, let from, let target):
            guard target.isFinite, isHeldLocked(holder) else { throw .invalidRequest }
            (owner, start) = (holder, from)
        case .release(let holder):
            guard isHeldLocked(holder) else { throw .invalidRequest }
            owner = holder
        }
        guard acceptedSession == request.session, pointerEffectLease?.matches(request.generations) == true
        else { throw .staleLease }
        guard sessionMayDragLocked(request.session) else {
            forceFailOpenLocked()
            throw .staleLease
        }
        switch request.operation {
        case .begin: dragLifecycle = KernelDragLifecycle(owner: owner, phase: .starting)
        case .move: dragLifecycle?.hasMoved = true
        case .release: break
        }
        let step = KernelDragStep(
            request: request, owner: owner, start: start, checks: checks, completion: completion,
            routedAt: checks.heldInput?.routedAt ?? routedInput.current)
        dragStepInFlight = step
        highestArmedPointerRequestGeneration = request.generations.request
        return step
    }

    private func isHeldLocked(_ owner: PointerDragOwner) -> Bool {
        dragLifecycle?.owner == owner && dragLifecycle?.phase == .held
    }

    /// A drag needs its open session, the permission and a runtime that reports in time. The release needs them too:
    /// without them, only the cleanup may release the button.
    private func sessionMayDragLocked(_ session: SessionToken) -> Bool {
        acceptedSession == session && hasPermission() && runtimeHeartbeatIsFreshLocked(at: monotonicNowNanoseconds())
    }

    // MARK: Running a step

    private func runDragStep(_ step: KernelDragStep) {
        let result = submit(step)
        let outcome = lock.withLock { () -> PointerDragOutcome? in
            // Then the button is up, also if the session has ended meanwhile.
            if step.request.operation.isRelease, result == .posted { pressedButton = nil }
            if let outcome = endDragStepLocked(step, result) { return outcome }
            if acceptedSession == step.request.session { forceFailOpenLocked() }
            releaseButtonLocked()
            return nil
        }
        if let outcome { return answer(step, outcome) }
        pointerCleanupQueue.async { [self] in
            let mayBeDown = lock.withLock { pressedButton?.owner == .drag(step.owner) }
            answer(
                step, mayBeDown ? .cleanupUncertain : .failedAndCleaned,
                moveIsUncertain: result == .postedButUnconfirmed && step.request.operation.isMove)
        }
    }

    /// Nil if the step has failed, or if its session has ended meanwhile.
    private func endDragStepLocked(
        _ step: KernelDragStep, _ result: PointerPrimitiveOutputResult?
    ) -> PointerDragOutcome? {
        guard sessionMayDragLocked(step.request.session) else { return nil }
        switch (step.request.operation, result) {
        case (.begin, .posted?):
            dragLifecycle?.phase = .held
            // Two scroll keys that cancel each other can still be held. They do nothing until they are pressed again,
            // as for the drag key.
            heldScrollKeys.removeAll(keepingCapacity: true)
            return .held(step.owner)
        case (.begin, .withheld?) where step.checks.heldInput?.ownerReleaseMayFollow == true:
            dragLifecycle = nil
            return .withheld(step.owner)
        case (.move, .posted?):
            return .moved(step.owner)
        case (.move, .withheld?):
            return .withheld(step.owner)
        case (.release, .posted?):
            dragLifecycle = nil
            return .released(step.owner)
        default:
            return nil
        }
    }

    private func answer(_ step: KernelDragStep, _ outcome: PointerDragOutcome, moveIsUncertain: Bool = false) {
        lock.withLock {
            dragStepInFlight = nil
            if dragLifecycle?.phase == .over { dragLifecycle = nil }
        }
        let answer = PointerDragAcknowledgement(
            request: step.request, outcome: outcome, moveIsUncertain: moveIsUncertain)
        pointerAcknowledgementQueue.async { step.completion(answer) }
    }

    /// Posts one step of a drag. Nil if a check refused it before macOS got it.
    ///
    /// The last check has three parts, in the order in which the output runs them. First the live reads, which can
    /// block: protected input, and the keys that a down or move depends on. Then the quick checks: the runtime's own
    /// state and the session. The held keys come last, after the output's own checks, because they alone may withhold a
    /// step. A release depends on no key, and protected input never refuses it.
    private func submit(_ step: KernelDragStep) -> PointerPrimitiveOutputResult? {
        let operation = step.request.operation
        let session = step.request.session
        let checks = step.checks
        guard lock.withLock({ sessionMayDragLocked(session) }) else { return nil }
        defer { lock.withLock { stepHasEndedLocked() } }

        let admission = PointerPrimitiveSubmissionAdmission()
        let probe: @Sendable (DesktopPoint) -> Bool = { [self] place in
            admission.probe {
                guard operation.isRelease || !typingIsProtected() else { return false }
                checks.heldInput?.probe()
                // The runtime can wait for an app, and a password field can have the keyboard after that.
                return checks.probe(place, true) && (operation.isRelease || !typingIsProtected())
            }
        }
        let isCurrent: @Sendable () -> Bool = { [self] in
            admission.check { checks.isCurrent() && lock.withLock { sessionMayDragLocked(session) } }
        }
        // Decided under the kernel's lock, which also orders every key event. So a second press, Escape or a late
        // key-up cannot fall between this answer and the event.
        let holdIsCurrent: @Sendable () -> Bool = { [self] in
            lock.withLock {
                guard sessionMayDragLocked(session), keysAdmitLocked(step) else { return false }
                stepBeginsLocked(isPress: operation.isPress, of: step.request.generations)
                if operation.isPress { dragLifecycle?.phase = .pressing }
                // The button comes up now, so a scroll key may follow (`pointerButtonMeetsScrollLocked`).
                if operation.isRelease { buttonKeyDrag?.isReleasing = true }
                return true
            }
        }
        let primitive: PointerDragPrimitive = switch operation {
        case .begin: .buttonDown
        case .move(_, _, let target): .move(to: target)
        case .release: .buttonUp
        }
        return pointerEffectOutput.postDrag(
            primitive, owner: step.owner, from: step.start, submissionProbe: probe, submissionIsCurrent: isCurrent,
            holdIsCurrent: holdIsCurrent,
            didSubmit: { [self] in if operation.isPress { dragDownWasSubmitted(step) } })
    }

    /// Called when macOS has the down. Only here is the button of a drag recorded as down, because a cleanup can
    /// release it while the output still waits for the confirmation. If the session has ended meanwhile, the button
    /// comes up again at once.
    private func dragDownWasSubmitted(_ step: KernelDragStep) {
        lock.withLock {
            pressedButton = PressedButton(button: step.owner.button, owner: .drag(step.owner))
            releaseButtonLocked()
        }
    }

    // MARK: The person's own mouse

    /// Tells the platform when Arpino begins to move the item of a drag, and when that drag is over. So it watches the
    /// mouse only then.
    ///
    /// The observer is called under the kernel's lock, on any thread, in the order of the changes. It must return at
    /// once and never call the kernel. Set it before the kernel starts.
    public func setDragObserver(_ observer: (@Sendable (Bool) -> Void)?) {
        lock.withLock { dragObserver = observer }
    }

    /// The person has moved the mouse. If Arpino moves an item at the same time, each would take it to another place.
    /// So that drag ends at once, and then the runtime hears of it.
    ///
    /// Before the first move of Arpino, a held button key is no more than the button of a mouse, and the hand may roll
    /// on. Once the release is asked for, the item drops anyway.
    public func mouseWasMoved() {
        lock.withLock {
            guard let drag = dragLifecycle, drag.hasMoved, acceptedSession == drag.owner.session,
                  dragStepInFlight?.request.operation.isRelease != true else { return }
            forceFailOpenLocked()
            // Under the lock, so the runtime hears of the mouse before it hears of a step that fails because of it.
            if let observer = mouseTakeoverObserver { pointerAcknowledgementQueue.async { observer(drag.owner) } }
        }
    }

    func setMouseTakeoverObserver(_ observer: (@Sendable (PointerDragOwner) -> Void)?) {
        lock.withLock { mouseTakeoverObserver = observer }
    }
}
