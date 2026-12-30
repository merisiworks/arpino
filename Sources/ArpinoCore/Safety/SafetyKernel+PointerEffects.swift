import Foundation

// Clicks, moves and scrolls, from the runtime's request to its one answer.
//
// The runtime announces an effect, and the kernel judges the request only then. Whatever changes the settings, the
// displays or the permissions ends the session, and the effect ends with it. So between two steps the kernel asks only
// whether the session is still open, and what the keys and macOS say now.
extension SafetyKernel {
    // MARK: Before an effect

    func armPointerEffect(_ request: PointerEffectRequest) -> Bool {
        lock.withLock {
            // A request for a session that is over changes nothing. A drag goes on, whatever else is asked for.
            guard acceptedSession == request.session, dragLifecycle == nil else { return false }
            guard armedPointerEffect == nil, pressedButton == nil,
                  pointerEffectLease?.matches(request.generations) == true,
                  request.generations.request > highestArmedPointerRequestGeneration,
                  request.plan.isValid, planFitsLocked(request),
                  runtimeHeartbeatIsFreshLocked(at: monotonicNowNanoseconds()) else {
                forceFailOpenLocked()
                return false
            }
            armedPointerEffect = request
            highestArmedPointerRequestGeneration = request.generations.request
            return true
        }
    }

    /// Whether the plan fits its mode and what happens after the effect. A key that comes later is judged before each
    /// step.
    private func planFitsLocked(_ request: PointerEffectRequest) -> Bool {
        let session = request.session
        return switch (request.completionPolicy, request.plan) {
        case (.continueDragPickup, .moveOnly):
            keyDragSession == session && pickupLocation == nil
        case _ where keyDragSession != nil:
            // While the drag key drags, nothing else acts.
            false
        case (.endSession, _):
            true
        case (.continueQuickSession, .moveAndClick(_, .primary, .one)):
            session.mode == .quick
        case (.continueContinuousGridSession, .moveAndClick), (.continueContinuousGridSession, .moveOnly):
            session.mode == .grid && session.scope == .display
        case (.continueFreeModeSession, .moveOnly), (.continueFreeModeSession, .scrollOnly),
             (.continueFreeModeSession, .lineScrollOnly):
            session.mode == .free
        case (.continueGuidedSelection(let release), .moveOnly):
            lastGuidedMoveRelease == release && noKeyIsHeldLocked()
        case (.openFreeMode, .moveOnly):
            session.mode != .free
        default:
            false
        }
    }

    /// Whether every key is up again that went down since the mode opened. An older key does not count: a password
    /// field can have hidden its release, and then it would seem to be down until its next press.
    func noKeyIsHeldLocked(but released: String? = nil) -> Bool {
        !keyOrigins.keys.contains { $0 != released && wasPressedInSessionLocked($0) }
    }

    // MARK: Running an effect

    func performPointerEffect(
        _ request: PointerEffectRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) {
        let isAnnounced = lock.withLock {
            guard armedPointerEffect == request, pointerEffectRecords[request.effectID] == nil else { return false }
            pointerEffectRecords[request.effectID] = PointerEffectRecord(
                request: request, checks: checks, completion: completion,
                routedAt: request.routedAt ?? checks.heldInput?.routedAt ?? routedInput.current)
            return true
        }
        guard isAnnounced else {
            let refusal = PointerEffectAcknowledgement(request: request, outcome: .rejected(.staleLease))
            return pointerAcknowledgementQueue.async { completion(refusal) }
        }
        pointerOutputQueue.async { [self] in
            let outcome = postSteps(of: request)
            if outcome != .committed { refusalLog?("effect ended: \(outcome)") }
            endPointerEffect(request, outcome)
        }
    }

    private func postSteps(of request: PointerEffectRequest) -> PointerEffectOutcome {
        switch pointerEffectOutput.begin(request) {
        case .ready: break
        case .stale: return .rejected(.staleLease)
        case .unavailable: return .rejected(.capabilityUnavailable)
        }
        var hasPosted = false
        for step in request.plan.primitives {
            if let refusal = refusal(of: request) { return hasPosted ? .failedAndCleaned : .rejected(refusal) }
            guard let result = submit(step, of: request) else {
                return hasPosted ? .failedAndCleaned : .rejected(.staleLease)
            }
            #if DEBUG
            lock.withLock { testHooks.plannedStepResult }?(step, result)
            #endif
            guard result == .posted else {
                lock.withLock { pointerEffectRecords[request.effectID]?.moveHasFailed = step.isMove }
                return .failedAndCleaned
            }
            hasPosted = true
            if step.isRelease {
                lock.withLock { if pressedButton?.owner == .effect(request) { pressedButton = nil } }
            }
        }
        return .committed
    }

    /// Why the effect cannot go on, or nil if it can.
    private func refusal(of request: PointerEffectRequest) -> PointerEffectRejection? {
        guard lock.withLock({ isCurrentLocked(request) }) else { return .staleLease }
        return hasPermission() && pointerEffectOutput.isAvailable ? nil : .capabilityUnavailable
    }

    /// Whether the session of this effect is still open and the runtime reports in time.
    private func isCurrentLocked(_ request: PointerEffectRequest) -> Bool {
        armedPointerEffect == request && runtimeHeartbeatIsFreshLocked(at: monotonicNowNanoseconds())
    }

    /// Posts one step. Nil if the last check refused it before macOS got it.
    ///
    /// The last check has two parts. Every live read can block, so the output runs them first: the kernel's read of
    /// protected input and of the held keys, then the runtime's own reads. The quick checks follow: the runtime's state
    /// and clocks, the session, the heartbeat, the permission and the keys, and then the output's own.
    private func submit(
        _ step: PointerEffectPrimitive, of request: PointerEffectRequest
    ) -> PointerPrimitiveOutputResult? {
        guard let record = lock.withLock({ pointerEffectRecords[request.effectID] }) else { return nil }
        defer { lock.withLock { stepHasEndedLocked() } }
        // The runtime knows whether the target is still there. After the first press that does not matter any more: a
        // click often changes what it clicks, and the rest of the click belongs to it all the same.
        let checks = record.hasPressed ? RuntimeSubmissionChecks() : record.checks
        let runtimeAgrees: @Sendable (Bool) -> Bool = { [self] agrees in
            if !agrees { lock.withLock { pointerEffectRecords[request.effectID]?.runtimeHasRefused = true } }
            return agrees
        }

        let admission = PointerPrimitiveSubmissionAdmission()
        let result = pointerEffectOutput.post(step, submissionProbe: { [self] place in
            admission.probe {
                guard step.isRelease || !typingIsProtected() else { return false }
                checks.heldInput?.probe()
                guard runtimeAgrees(checks.probe(place, step.isPress)) else { return false }
                // The runtime can have waited for an app, and a password field can have the keyboard now.
                return step.isRelease || !typingIsProtected()
            }
        }, submissionIsCurrent: { [self] in
            admission.check {
                runtimeAgrees(checks.isCurrent()) && lock.withLock { claimLocked(step, of: request) }
            }
        }) { [self] start in
            if step.isMove { checks.moveIsMade(start) }
            stepWasSubmitted(step, of: request)
        }
        // A refused step posted nothing. Any other failure is the output's own.
        return admission.wasDenied && result == .failedBeforePosting ? nil : result
    }

    /// The last decision about a step. The kernel's lock also orders every key. So a key that came first is judged
    /// here, and a later one finds the step posted. Once the first press is posted, a key refuses the rest of a click
    /// only if it ends the session, as Escape does.
    private func claimLocked(_ step: PointerEffectPrimitive, of request: PointerEffectRequest) -> Bool {
        guard isCurrentLocked(request), hasPermission(), let effect = pointerEffectRecords[request.effectID],
              effect.hasPressed || keysAdmitLocked(effect) else { return false }
        // The release of a grid key allows one move.
        if case .continueGuidedSelection = request.completionPolicy { lastGuidedMoveRelease = nil }
        stepBeginsLocked(isPress: step.isPress, of: request.generations)
        return true
    }

    /// From here on, macOS can have the step. If it is a press, nobody may say any more that this request did nothing.
    func stepBeginsLocked(isPress: Bool, of request: PointerEffectGenerations) {
        stepIsOnItsWay = true
        guard isPress else { return }
        lastPressRequest = request.request
        pressIsOnItsWay = true
    }

    /// Called when macOS has the event, before anything waits for a confirmation. Only here is the button of an effect
    /// recorded as down. If the session has ended meanwhile, the button comes up again at once.
    private func stepWasSubmitted(_ step: PointerEffectPrimitive, of request: PointerEffectRequest) {
        guard case .buttonDown(let button) = step else { return }
        lock.withLock {
            pointerEffectRecords[request.effectID]?.presses += 1
            if !request.completionPolicy.allowsTheNextClick { sessionOfTheLastClick = request.session }
            pressedButton = PressedButton(button: button, owner: .effect(request))
            releaseButtonLocked()
        }
    }

    /// The output has answered one step. If a button is down now, it is recorded already.
    func stepHasEndedLocked() {
        stepIsOnItsWay = false
        if pressIsOnItsWay { pressIsOnItsWay = false }
    }

    // MARK: Taking a click back

    func failOpen(unlessPressedBy request: UInt64?) -> Bool {
        lock.withLock {
            if let request, request == lastPressRequest { return false }
            forceFailOpenLocked()
            return true
        }
    }

    // MARK: The end of an effect

    /// Judges how the effect has ended, releases what it still holds, and then tells the runtime.
    private func endPointerEffect(_ request: PointerEffectRequest, _ outcome: PointerEffectOutcome) {
        let buttonIsUp = lock.withLock {
            recordEndLocked(of: request, outcome)
            releaseButtonLocked()
            return pressedButton == nil
        }
        if buttonIsUp { return answerPointerEffect(request) }
        pointerCleanupQueue.async { [self] in answerPointerEffect(request) }
    }

    private func recordEndLocked(of request: PointerEffectRequest, _ given: PointerEffectOutcome) {
        guard var effect = pointerEffectRecords[request.effectID] else { return }
        var outcome = given
        if !isCurrentLocked(request) {
            // The session ended during the last step.
            if outcome == .committed { outcome = .failedAndCleaned }
        } else if effect.runtimeHasRefused || outcome == .rejected(.staleLease) && isWithheldByKeysLocked(effect) {
            outcome = .withheld
        }
        effect.outcome = outcome
        pointerEffectRecords[request.effectID] = effect

        switch outcome {
        case .withheld:
            return
        case .committed where request.completionPolicy != .endSession:
            if case .continueDragPickup = request.completionPolicy { pickupLocation = request.plan.place }
        case .committed, .rejected, .failedAndCleaned, .cleanupUncertain:
            if acceptedSession == request.session { forceFailOpenLocked() }
        }
    }

    /// Whether only the keys have refused this effect, and its mode stays open. This is one step of Free Mode, a move
    /// that the person did not ask for, or the move to an item whose drag key was read as up.
    private func isWithheldByKeysLocked(_ effect: PointerEffectRecord) -> Bool {
        switch effect.request.completionPolicy {
        case .continueFreeModeSession, .continueGuidedSelection: !keysAdmitLocked(effect)
        case .continueDragPickup: effect.checks.heldInput?.ownerReleaseMayFollow == true
        case .endSession, .continueQuickSession, .continueContinuousGridSession, .openFreeMode: false
        }
    }

    /// Tells the runtime how an effect has ended, after the cleanup of its button. If that has failed, the runtime
    /// hears `.cleanupUncertain`, so that it closes the mode and its overlay.
    private func answerPointerEffect(_ request: PointerEffectRequest) {
        let ended = lock.withLock { () -> (effect: PointerEffectRecord, outcome: PointerEffectOutcome)? in
            guard let effect = pointerEffectRecords.removeValue(forKey: request.effectID),
                  let outcome = effect.outcome else { return nil }
            return (effect, pressedButton?.owner == .effect(request) ? .cleanupUncertain : outcome)
        }
        guard let (effect, outcome) = ended else { return }
        pointerEffectOutput.finish(effectID: request.effectID)
        lock.withLock { if armedPointerEffect == request { armedPointerEffect = nil } }
        let answer = PointerEffectAcknowledgement(
            request: request, outcome: outcome, presses: effect.presses, moveHasFailed: effect.moveHasFailed)
        pointerAcknowledgementQueue.async { effect.completion(answer) }
    }
}
