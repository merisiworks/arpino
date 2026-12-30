import Foundation

// Guided in a chosen cell: if there is exactly one control, the pointer goes to it by itself. Of several, Tab chooses
// one.
extension AppRuntime {
    // MARK: Searching the cell

    /// The key of the cell is up, or Tab was pressed, so the search begins. The small grid stays on screen, and the
    /// person can go on in it. Without a release that permits it, the pointer does not move by itself.
    func searchCellLocked(
        _ cell: RuntimeGuidedCell, _ session: OpenSession, _ release: GuidedMoveRelease?
    ) -> FollowUp? {
        session.guidedCell?.isSearched = true
        session.guidedCell?.automaticMove = release
        return FollowUp(work: [{ [self] in
            guidedTargetProvider?.propose(cell.query) { [weak self] outcome in
                self?.cellSearchEnded(cell.query, outcome)
            }
        }])
    }

    private func cellSearchEnded(_ query: GuidedTargetQuery, _ outcome: GuidedTargetQueryOutcome) {
        change {
            guard let session = openSession, let cell = session.guidedCell, cell.query == query,
                  session.geometryIsCurrent else { return nil }
            guard case .found(let controls, let isComplete) = outcome, query.admits(controls),
                  chooseCenterLocked(session) else {
                retireCellSearchLocked(session)
                // Without a control, the small grid goes on as if nothing had happened. But Tab has asked for one.
                guard cell.choice != nil, chooseCenterLocked(session) else { return nil }
                session.guidance = RuntimeGuidance(
                    query: query, phase: .settled(outcome.stateWithoutControl(for: query.kind)))
                controlIsMissingLocked(session)
                return nextFrameLocked(session)
            }
            // If there can be more controls, the person decides.
            let movesThere = controls.count == 1 && isComplete && session.environment.settings.movesToOnlyControl
                && session.environment.capability.clicksAreOn
            let release = movesThere ? cell.automaticMove : nil
            let choice = controls.place(of: cell.choice ?? 0)
            session.guidedCell = nil
            session.guidance = RuntimeGuidance(
                query: query, phase: release.map { .acting(controls[0], .move($0)) } ?? .proposed(controls[choice]),
                choices: controls.count > 1 ? controls : nil, choice: choice, choiceIsEarly: cell.choice != nil)
            return nextFrameLocked(session)
        }
    }

    // MARK: Moving to the control

    /// The pointer goes to the only control by itself, but only as long as the person does nothing and the window stays
    /// as it is. After any key, the control is just suggested, and the key does what it always does then.
    func dropAutomaticMoveLocked(_ session: OpenSession) {
        session.guidedCell?.automaticMove = nil
        guard case .acting(let control, .move) = session.guidance?.phase else { return }
        session.guidance?.phase = .proposed(control)
        // If macOS does not have the move yet, it never gets it. A key has taken it back in the kernel, and after a
        // change of the window its permit refuses it.
        session.pendingEffect = nil
    }

    /// The pointer is at the control. The next key can click it.
    func movedToControlLocked(_ session: OpenSession) -> FollowUp? {
        guard case .acting(let control, .move) = session.guidance?.phase else { return cancelSessionLocked() }
        session.guidance?.phase = .proposed(control)
        return nil
    }

    /// Takes the suggestion back. The small grid of the cell is on screen again.
    ///
    /// - Parameter refusal: Why the click that the person has asked for is not made.
    func backToCellLocked(_ session: OpenSession, after refusal: OverlayGuidanceState? = nil) -> FollowUp {
        retireGuidanceLocked(session)
        _ = session.grid.handle(.undo)
        return nextFrameLocked(session, after: refusal)
    }
}
