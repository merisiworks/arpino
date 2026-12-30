import Foundation

// Clicks, moves and scrolls: the request, its way through the kernel, and what follows from the answer.
//
// Only one thing is on its way at a time, in every mode. When it ends, or when the overlay shows a new frame,
// `nextStepLocked` looks at what is wanted then and begins the next one. So nothing piles up, and a key that was let go
// meanwhile moves nothing any more.

/// What is on its way outside the runtime. It can outlive its session, and nothing new begins before it ends.
enum PointerWork: Equatable {
    /// macOS is asked where the pointer is.
    case read
    case effect(PointerEffectRequest)
    case dragStep(PointerDragRequest)
}

extension AppRuntime {
    // MARK: What comes next

    func startNextStep() { change { nextStepLocked() } }

    /// Begins the next step, if it is time for one. Nil if there is nothing to do.
    func nextStepLocked() -> FollowUp? {
        guard let session = openSession else { return nil }
        return dragKeyStepLocked(session) ?? goToGoalLocked(session) ?? buttonDragStepLocked(session)
            ?? owedLinesLocked(session) ?? clickLocked(session) ?? tickLocked(session) ?? actOnSpotLocked(session)
            ?? repeatClickLocked(session) ?? actOnControlLocked(session) ?? actOnLabelLocked(session)
    }

    // MARK: Clicks of the grid

    /// Where a click key would click now. Nil as long as nothing is chosen.
    func chosenPlaceLocked(_ session: OpenSession) -> DesktopPoint? {
        if let control = session.guidance?.marked { return control.target }
        return session.grid.hasChoice ? session.geometry.desktopPoint(at: session.grid.clickSpot) : nil
    }

    /// A key that clicks is down, or its click is not done yet. Until the key is up, the arrow keys still move the
    /// spot, and Delete takes the click back.
    func clickIsDecidedLocked(_ session: OpenSession) -> Bool {
        session.clickingKey != nil || session.quickMode?.clickingKey != nil || session.guidance?.press != nil
            || session.repeatProposal != nil || clickWaitsLocked(session)
    }

    /// That key is up. So the click is certain, although it may still wait for the overlay or for the app. The key of
    /// Free Mode sends the pointer there in the same way.
    func clickWaitsLocked(_ session: OpenSession) -> Bool {
        (session.quickMode?.clickingKey ?? session.clickingKey)?.isReleased == true
            || session.guidance?.isDecided == true || session.repeatProposal?.isReleased == true
    }

    /// The person has asked for a click or a pickup, and as far as the runtime knows, its button is not down yet.
    func pressWaitsLocked(_ session: OpenSession) -> Bool {
        if session.pendingEffect?.request.plan.button != nil { return true }
        if let drag = session.keyDrag {
            return (drag.phase == .movingToItem || drag.phase == .pickingUp) && session.drag?.owner == nil
        }
        if let freeMode = session.freeMode {
            return session.drag.map { $0.owner == nil } ?? (freeMode.motion?.clickWaits == true)
        }
        return clickWaitsLocked(session) && !freeModeFollowsLocked(session)
    }

    /// The key of Free Mode was pressed. The pointer goes to what is chosen, and Free Mode opens there.
    func freeModeFollowsLocked(_ session: OpenSession) -> Bool {
        if case .acting(_, .freeMode) = session.guidance?.phase { return true }
        return (session.quickMode?.clickingKey ?? session.clickingKey)?.opensFreeMode == true
    }

    /// Acts at the chosen spot. Nil until the key is up and the overlay shows the spot.
    func actOnSpotLocked(_ session: OpenSession) -> FollowUp? {
        guard canActLocked(session), let key = session.clickingKey, key.isReleased else { return nil }
        return sendLocked(
            PointerEffectPlan(key.action, at: session.geometry.desktopPoint(at: session.grid.clickSpot)),
            then: key.opensFreeMode ? .openFreeMode
                : session.grid.isContinuous ? .continueContinuousGridSession : .endSession,
            in: session, modifiers: key.modifiers)
    }

    func canActLocked(_ session: OpenSession) -> Bool {
        session.environment.capability.clicksAreOn && session.geometryIsCurrent && pointerWork == nil
    }

    // MARK: Sending

    /// Asks the kernel for one effect. Nil if the overlay on screen is out of date, because every effect belongs to
    /// what the person sees.
    func sendLocked(
        _ plan: PointerEffectPlan, then policy: PointerEffectCompletionPolicy = .endSession, in session: OpenSession,
        modifiers: Set<KeyModifier> = [], routedAt: UInt64? = nil, on target: OutputTarget? = nil,
        heldInput: RuntimeHeldInputAuthorization? = nil
    ) -> FollowUp? {
        guard let frame = visibleFrameLocked else { return nil }
        let generations = nextGenerationsLocked(session, frame: frame)
        let permit = makePermit(session, frame: frame, on: target)
        let request = PointerEffectRequest(
            effectID: "\(generations.request)", session: session.token, generations: generations, plan: plan,
            completionPolicy: policy, routedAt: routedAt, modifiers: modifiers,
            placeIsChecked: !permit.target.isEmpty)
        guard safetyKernel.armPointerEffect(request) else { return endSessionLocked() }
        // From here on, the kernel always answers.
        let effect = PendingEffect(request: request, permit: permit, heldInput: heldInput)
        session.pendingEffect = effect
        pointerWork = .effect(request)
        return FollowUp(work: [{ [self] in
            safetyKernel.performPointerEffect(request, checks: permit.checks(heldInput)) { [weak self] answer in
                self?.effectEnded(effect, answer)
            }
        }])
    }

    /// What the next request belongs to, with a number of its own.
    func nextGenerationsLocked(_ session: OpenSession, frame: UInt64) -> PointerEffectGenerations {
        pointerRequestCount += 1
        let environment = session.environment
        return PointerEffectGenerations(
            configuration: environment.configurationGeneration, display: environment.displaySnapshot.generation,
            capability: environment.capability.generation, presentation: frame, request: pointerRequestCount)
    }

    /// In the mode of a window, every output belongs to that window.
    func makePermit(
        _ session: OpenSession, frame: UInt64, on target: OutputTarget? = nil
    ) -> OutputPermit {
        OutputPermit(
            frame: frame, of: frames, on: target ?? OutputTarget(window: session.window),
            limit: session.freeMode?.limit, nowNanoseconds: nowNanoseconds)
    }

    // MARK: Afterwards

    private func effectEnded(_ effect: PendingEffect, _ answer: PointerEffectAcknowledgement) {
        change {
            if pointerWork == .effect(effect.request) { pointerWork = nil }
            if answer.outcome == .committed, let place = effect.request.plan.destination {
                pointerArrivedLocked(at: place)
            }
            guard let session = openSession, session.pendingEffect?.request == effect.request else {
                // A key has taken the step back, or its session is over.
                if answer.outcome == .committed || answer.outcome == .withheld { return nextStepLocked() }
                return cancelSessionLocked(effect.request.session, reason: answer.closingReason) ?? nextStepLocked()
            }
            session.pendingEffect = nil
            if answer.outcome == .withheld, let refusal = effect.permit.refusal {
                return refusedLocked(refusal, effect, session)
            }
            if answer.outcome == .committed, effect.request.completionPolicy.keepsItsMode, !session.geometryIsCurrent,
               let search = session.windowSearch {
                // The click on a checkbox is done, and the window that it has changed gets new labels.
                if effect.request.completionPolicy == .continueQuickSession { session.quickMode?.clickingKey = nil }
                return windowChangedLocked(search)
            }
            var next: FollowUp?
            switch effect.request.completionPolicy {
            case .continueFreeModeSession: return freeModeStepEndedLocked(session, effect, answer)
            case .continueDragPickup: return movedToItemLocked(session, answer)
            case .continueGuidedSelection where answer.outcome == .committed: return movedToControlLocked(session)
            case .openFreeMode where answer.outcome == .committed: return openFreeModeThereLocked(session, effect)
            case .continueQuickSession where answer.outcome == .committed: next = nextLabelLocked(session)
            case .continueContinuousGridSession where answer.outcome == .committed:
                next = nextGridLocked(session, after: effect)
            case .continueGuidedSelection, .openFreeMode, .continueQuickSession, .continueContinuousGridSession,
                 .endSession: break
            }
            return next ?? endSessionLocked(
                reason: answer.closingReason, afterAction: answer.outcome == .committed)
        }
        // The last check can have read the drag key as up. Then the next check must come in time.
        if answer.outcome == .withheld { armHeldKeyCheck(for: effect.request.session) }
    }

    /// The last look has refused an output, and no button went down. The kernel leaves the mode open then.
    private func refusedLocked(
        _ refusal: OutputPermit.Refusal, _ effect: PendingEffect, _ session: OpenSession
    ) -> FollowUp? {
        // The person has not asked for this move, so the grid goes on without it.
        if case .continueGuidedSelection = effect.request.completionPolicy { return backToCellLocked(session) }
        if session.freeMode == nil, session.keyDrag == nil {
            // The overlay says so, and the person can choose again.
            switch refusal {
            case .control, .noAnswer:
                guard let quick = session.quickMode else {
                    return controlIsGoneLocked(refusal == .control ? .changed : .expired, session)
                }
                return findControlsAgainLocked(
                    quick, session,
                    after: refusal == .control ? QuickModeStatus.controlChanged : QuickModeStatus.appDidNotAnswer)
            case .overlay, .window: break
            }
        }
        return endSessionLocked(reason: closingReasonLocked(refusal, session))
    }

    /// Why the mode closes if its permit has refused an output.
    func closingReasonLocked(_ refusal: OutputPermit.Refusal?, _ session: OpenSession) -> ClosingReason? {
        switch refusal {
        case .control, .noAnswer: .controlChanged
        case .window: windowChangeLocked(session)
        case .overlay, nil: nil
        }
    }

    /// In Continuous Grid, the next grid follows. A move is no click, so the repeat key then keeps the click before it.
    private func nextGridLocked(_ session: OpenSession, after effect: PendingEffect) -> FollowUp {
        if session.clickingKey != nil, case .moveAndClick(_, let button, let count) = effect.request.plan {
            session.lastClick = RepeatableClick(
                point: session.grid.clickSpot, action: .click(button, count), modifiers: effect.request.modifiers)
        }
        session.grid.startOver()
        session.clickingKey = nil
        session.repeatProposal = nil
        return nextFrameLocked(session)
    }
}
