import Foundation

// Guided: looks for a control near the chosen spot and suggests it.
extension AppRuntime {
    // MARK: Searching

    /// The search that the choice of a spot begins by itself, in the part of the grid that was chosen with it. Nil if
    /// Guided is off, and in Continuous Grid.
    func automaticQueryLocked(_ session: OpenSession) -> GuidedTargetQuery? {
        guard session.environment.settings.isGuided, !session.grid.isContinuous else { return nil }
        return makeQueryLocked(session, .automatic, at: session.grid.clickSpot, in: chosenPartLocked(session))
    }

    /// The search of C, around the middle of what is chosen so far.
    func wideQueryLocked(_ session: OpenSession, around spot: NormalizedGridPoint) -> GuidedTargetQuery? {
        makeQueryLocked(session, .manual, at: spot, in: GuidedTargetQuery.wideArea(
            around: session.geometry.desktopPoint(at: spot), chosen: chosenPartLocked(session),
            in: session.geometry.targetFrame))
    }

    func makeQueryLocked(
        _ session: OpenSession, _ kind: GuidedTargetQueryKind, at spot: NormalizedGridPoint, in area: DesktopRect?
    ) -> GuidedTargetQuery? {
        guard guidedTargetProvider != nil, session.geometryIsCurrent, let area else { return nil }
        guidanceAttemptCount += 1
        return GuidedTargetQuery(
            attempt: guidanceAttemptCount, kind: kind, anchor: session.geometry.desktopPoint(at: spot), area: area)
    }

    /// The row, the cell or the small cell that is chosen.
    func chosenPartLocked(_ session: OpenSession) -> DesktopRect {
        session.grid.snapshot.selectedRegion.map(session.geometry.desktopRect(of:)) ?? session.geometry.targetFrame
    }

    /// The answer can come at any time and on any thread.
    func search(_ query: GuidedTargetQuery) {
        guidedTargetProvider?.propose(query) { [weak self] outcome in self?.searchEnded(query, outcome) }
    }

    private func searchEnded(_ query: GuidedTargetQuery, _ outcome: GuidedTargetQueryOutcome) {
        change {
            guard let session = guidedSessionLocked(query.attempt), let guidance = session.guidance,
                  guidance.phase == .searching else { return nil }
            if case .found(let controls, _) = outcome, query.admits(controls) {
                let choice = controls.place(of: guidance.choice)
                session.guidance?.choices = controls.count > 1 ? controls : nil
                session.guidance?.choice = choice
                session.guidance?.offer(.proposed(controls[choice]))
            } else {
                session.guidance?.offer(.settled(outcome.stateWithoutControl(for: query.kind)))
                if guidance.isAwaited { controlIsMissingLocked(session) }
            }
            return nextFrameLocked(session)
        }
    }

    /// The open session, if this attempt still counts there.
    func guidedSessionLocked(_ attempt: UInt64) -> OpenSession? {
        guard let session = openSession, session.guidance?.attempt == attempt, session.geometryIsCurrent
        else { return nil }
        return session
    }

    // MARK: Ending

    /// Takes the suggestion back and ends every search.
    func retireGuidanceLocked(_ session: OpenSession) {
        retireCellSearchLocked(session)
        guard let guidance = session.guidance else { return }
        session.guidance = nil
        guidedTargetProvider?.cancel(attempt: guidance.attempt)
    }

    func retireCellSearchLocked(_ session: OpenSession) {
        guard let cell = session.guidedCell else { return }
        session.guidedCell = nil
        guidedTargetProvider?.cancel(attempt: cell.query.attempt)
    }

    // MARK: On the overlay

    func guidanceAnnotationLocked(_ session: OpenSession) -> OverlayGuidanceAnnotation? {
        guard let guidance = session.guidance else { return nil }
        func annotation(
            _ state: OverlayGuidanceState, _ control: GuidedTargetProposal? = nil
        ) -> OverlayGuidanceAnnotation {
            OverlayGuidanceAnnotation(
                state: state,
                proposedPoint: control.flatMap { session.geometry.gridPoint(at: $0.target) },
                proposedControl: control.flatMap { session.geometry.gridRect(over: $0.controlFrame) },
                isAccepted: guidance.press != nil || guidance.isDecided,
                clicksAreOn: session.environment.capability.clicksAreOn,
                choiceNumber: guidance.choices == nil ? nil : guidance.choice + 1,
                choiceCount: guidance.choices?.count,
                clickKeyName: session.environment.settings.actionKeys.name(of: .click))
        }
        return switch guidance.phase {
        case .awaitingRelease: annotation(.awaitingRelease)
        case .searching: annotation(.searching)
        case .proposed(let control), .acting(let control, _): annotation(.proposed, control)
        case .settled(let state): annotation(state)
        }
    }
}
