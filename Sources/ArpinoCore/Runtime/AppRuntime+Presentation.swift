import Foundation

// The overlay: making a frame, and what follows once it is on screen.
extension AppRuntime {
    // MARK: Frames

    /// Shows the session as it is now. An output that belongs to the frame before is refused from now on, because the
    /// person must see what a click will do.
    ///
    /// - Parameter refusal: Why a click was not made. Only this frame says it, because the next one follows a key.
    func nextFrameLocked(_ session: OpenSession, after refusal: OverlayGuidanceState? = nil) -> FollowUp {
        // The labels and the grid of a window fit only while it stays as it is.
        if !session.geometryIsCurrent, let search = session.windowSearch { return windowChangedLocked(search) }
        let number = frames.next()
        var frame = makeFrameLocked(session, number: number)
        frame.refusal = refusal
        frames.makeCurrent(number)
        runtimeSnapshot = RuntimeSnapshot(phase: .modeOpen, activePresentationGeneration: number)
        session.freeMode?.motion?.needsFrame = false
        session.keyDrag?.needsFrame = false
        return FollowUp(frame: frame)
    }

    private func makeFrameLocked(_ session: OpenSession, number: UInt64) -> OverlayFrame {
        var frame = OverlayFrame(
            presentationGeneration: number, environment: session.environment, geometry: session.geometry,
            grid: session.grid.snapshot, freeMode: freeModeViewLocked(session),
            quickMode: quickAnnotationLocked(session))
        guard frame.quickMode == nil else { return frame }
        frame.action = actionLocked(session)
        if let place = session.keyDrag?.nextPlace, session.freeMode == nil {
            frame.reticle = session.geometry.gridPoint(at: place)
        }
        frame.releaseActs = frame.clicksAreOn && session.clickingKey?.isReleased == false
        frame.guidance = guidanceAnnotationLocked(session)
        frame.showsFaintSubgrid = session.guidance?.query.kind == .wholeCell
            && frame.guidance?.proposedControl != nil && !clickIsDecidedLocked(session)
        frame.gridRepeatKeyName = repeatKeyNameLocked(session)
        frame.gridRepeat = session.repeatProposal.map {
            OverlayGridRepeatAnnotation(
                target: session.geometry.mark(at: $0.click.point), action: $0.click.action,
                keyName: KeyLegends.name(of: session.environment.settings.repeatKey))
        }
        frame.dragStatus = session.keyDrag?.status(
            isSteering: session.freeMode != nil, hasChoice: session.grid.hasChoice)
        return frame
    }

    /// What the overlay shows at its mark: what really comes next there. A click key brings its own click, and the drag
    /// key always takes the primary button. As long as nothing is decided, this is what the confirm key does.
    func actionLocked(_ session: OpenSession) -> PointerAction {
        if session.keyDrag != nil { return .primaryClick }
        if let proposal = session.repeatProposal { return proposal.click.action }
        if let press = session.guidance?.press?.selection { return press.action }
        return session.guidance?.acceptedAction ?? session.clickingKey?.action
            ?? session.grid.pointerSelection.action
    }

    /// True while the newest frame is on screen, so that a key can act on what the person sees.
    var frameIsVisibleLocked: Bool { visibleFrameLocked != nil }

    /// The number of the frame on screen, if it is the newest one.
    var visibleFrameLocked: UInt64? {
        let visible = runtimeSnapshot.visiblyPresentedGeneration
        return visible == runtimeSnapshot.activePresentationGeneration ? visible : nil
    }

    /// The overlay says whether it could show a frame.
    func presentationCompleted(_ outcome: OverlayPresentationOutcome) {
        change {
            let number = outcome.generation
            guard frames.isCurrent(number), let session = openSession else { return nil }
            if case .unavailable = outcome {
                // The overlay shows no names while a password is typed. That closes the mode, as at any other moment.
                if session.quickMode?.typing?.nameGuard.hasRefused == true { return cancelSessionLocked() }
                return stopLocked(.unavailable(.noDisplay))
            }
            runtimeSnapshot = RuntimeSnapshot(
                phase: .modeOpen, activePresentationGeneration: number, visiblyPresentedGeneration: number)
            if session.quickMode?.isLoading != true { session.isInUse = true }
            if session.quickMode?.typing != nil { session.quickMode?.labelsWereVisible = true }
            session.guidance?.isSeen = true
            // Whatever has waited for this frame goes on now, for example a click whose key is up already.
            let goOn = { [self] in startNextStep() }
            return FollowUp(
                status: prepareStatusLocked(.modeOpen),
                work: [forgetChosenLaterLocked(session), goOn].compactMap(\.self))
        }
    }
}
