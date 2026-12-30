import Foundation

// Free Mode: opening it, and closing it after a time without a key.
extension AppRuntime {
    // MARK: Opening

    /// Free Mode opens at what the person has chosen. So the pointer goes there first, with the same last look as for a
    /// click, and only then the mode opens. Nil if it opens where the pointer is.
    ///
    /// The grid can be on another display than the pointer. Free Mode never leaves its display, so then it opens in the
    /// middle of the grid.
    func goToChosenLocked(_ session: OpenSession, pointer: DesktopPoint?) -> FollowUp? {
        guard session.environment.capability.clicksAreOn, session.freeMode == nil, session.keyDrag == nil
        else { return nil }
        dropAutomaticMoveLocked(session)
        if let quick = session.quickMode {
            if labelWasEarlyLocked || quick.choiceIsUnfinished {
                // The person means a control, and it is not chosen. So the next keys would not mean what is under the
                // pointer.
                forgetTypingLocked(namesStillCount: true)
                return .wait
            }
            guard quick.typing?.selectedHint != nil else { return nil }
            quick.clickingKey = .freeMode
            return labelIsChosenLocked(quick, session) ?? .wait
        }
        if let control = session.guidance?.marked {
            session.guidance?.phase = .acting(control, .freeMode)
        } else {
            let pointerIsThere = pointer.map(session.geometry.display.frame.contains) == true
            guard session.grid.hasChoice || !pointerIsThere else { return nil }
            session.clickingKey = .freeMode
            if session.guidance != nil {
                // The overlay may be about to mark a control, and the person has not seen it yet.
                retireGuidanceLocked(session)
                return nextFrameLocked(session)
            }
            retireCellSearchLocked(session)
        }
        return nextStepLocked() ?? .wait
    }

    /// The pointer is at what was chosen. The keys that have come meanwhile count as soon as Free Mode is open. But
    /// they mean this window, so they do not count in another one.
    func openFreeModeThereLocked(_ session: OpenSession, _ effect: PendingEffect) -> FollowUp? {
        guard let point = effect.request.plan.place, session.geometryIsCurrent
        else { return endSessionLocked(reason: windowChangeLocked(session)) }
        let chosen = session.handOver(effect.permit.target, at: point)
        let followUp = openLocked(.free, at: point)
        openSession?.freeMode?.chosen = chosen
        return followUp ?? endSessionLocked()
    }

    /// Free Mode is on screen. As soon as the person can have seen that, a key means whatever is under the pointer. So
    /// what was chosen before is forgotten then, and the name of a control with it.
    func forgetChosenLaterLocked(_ session: OpenSession) -> (() -> Void)? {
        guard let freeMode = session.freeMode, let chosen = freeMode.chosen, chosen.shownAt == nil else { return nil }
        chosen.shownAt = nowNanoseconds()
        let timer = freeMode.chosenTimer, token = session.token
        return { [self] in
            timer.add(timers.limits.schedule(afterNanoseconds: ChosenTarget.reactionTime) { [weak self] in
                self?.forgetChosen(in: token)
            })
        }
    }

    private func forgetChosen(in token: SessionToken) {
        change {
            openSessionLocked(token)?.freeMode?.chosen = nil
            return nil
        }
    }

    func beginFreeModeLocked(_ session: OpenSession, at pointer: DesktopPoint?) -> FollowUp {
        let environment = session.environment
        let freeMode = RuntimeFreeMode(
            motion: makeFreeModeMotion(in: environment),
            limit: FreeModeTimeLimit(
                seconds: environment.settings.freeMode.autoOffSeconds, now: nowNanoseconds()),
            origin: pointer.flatMap(session.geometry.gridPoint))
        session.freeMode = freeMode
        return nextFrameLocked(session).afterFrame(startLimitTimerLocked(freeMode))
    }

    /// Nil while clicks are off. The keys of Free Mode then change nothing but the overlay.
    func makeFreeModeMotion(in environment: RuntimeEnvironment) -> RuntimeFreeModeMotion? {
        guard environment.capability.clicksAreOn else { return nil }
        return RuntimeFreeModeMotion(steps: FreeModeSteps(environment.settings.freeMode))
    }

    /// Free Mode as the next frame shows it. Nil in the grid.
    func freeModeViewLocked(_ session: OpenSession) -> OverlayFreeMode? {
        guard let freeMode = session.freeMode else { return nil }
        let settings = session.environment.settings
        return OverlayFreeMode(
            freeMode.keys, clicksOnRelease: freeMode.motion?.clickAndExit != nil,
            origin: freeMode.origin,
            keyHint: OverlayFreeMode.keyHint(
                for: settings.freeMode.keys, exitKey: freeMode.motion == nil ? nil : settings.clickAndExitKey),
            closesAfterSeconds: settings.freeMode.autoOffSeconds)
    }

    // MARK: Closing by itself

    /// Waits for the end of the limit. A key only moves that end, so the timer can come too early and then waits for
    /// the rest.
    private func startLimitTimerLocked(_ freeMode: RuntimeFreeMode) -> () -> Void {
        let timer = CancellableWork(), limit = freeMode.limit
        freeMode.limitTimer = timer
        return { [self] in
            guard let left = limit.remaining(at: nowNanoseconds()) else { return }
            timer.add(timers.limits.schedule(afterNanoseconds: left) { [weak self] in
                self?.limitTimerFired(timer)
            })
        }
    }

    private func limitTimerFired(_ timer: CancellableWork) {
        change {
            guard let freeMode = openSession?.freeMode, freeMode.limitTimer === timer,
                  let left = freeMode.limit.remaining(at: nowNanoseconds()) else { return nil }
            return left == 0 ? endSessionLocked() : FollowUp(work: [startLimitTimerLocked(freeMode)])
        }
    }
}
