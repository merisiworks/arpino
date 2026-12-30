import Foundation

// The grid: choosing a row, a column and a spot, and changing the display.
extension AppRuntime {
    // MARK: Choosing

    /// A key of the grid goes down. The last one decides about the spot: in Guided, its release begins the search for a
    /// control there, and otherwise its release clicks.
    func gridKeyPressedLocked(_ key: String, _ session: OpenSession) -> FollowUp? {
        let before = session.grid
        // A suggestion stays until the person accepts it, goes back or searches again.
        guard session.pendingEffect == nil, session.guidance == nil, session.clickingKey == nil,
              session.grid.handle(.selectionKey(key)).accepted else { return nil }
        let grid = session.grid.snapshot
        if !grid.isContinuous { session.lastClick = nil }
        if session.grid.isFinal {
            if let query = automaticQueryLocked(session) {
                session.guidance = RuntimeGuidance(query: query, phase: .awaitingRelease, key: key)
            } else {
                session.clickingKey = ClickingKey(
                    key: key, action: grid.pointerSelection.action, gridBefore: before)
            }
        } else if grid.stage == .cellSelected, let middle = grid.reticle, !grid.isContinuous,
                  session.environment.settings.isGuided,
                  let query = makeQueryLocked(session, .wholeCell, at: middle, in: chosenPartLocked(session)) {
            session.guidedCell = RuntimeGuidedCell(query: query, key: key)
        }
        return nextFrameLocked(session)
    }

    func gridKeyReleasedLocked(
        _ key: String, _ session: OpenSession, moveRelease: GuidedMoveRelease?
    ) -> FollowUp? {
        if let cell = session.guidedCell, cell.key == key, !cell.isSearched {
            return searchCellLocked(cell, session, moveRelease)
        }
        if let guidance = session.guidance, guidance.phase == .awaitingRelease, guidance.key == key {
            return searchNowLocked(guidance.query, session)
        }
        return clickingKeyReleasedLocked(key, session)
    }

    /// Delete takes back one step. While a key is down that will click, that is this key with all steps since then, and
    /// everything before it stays. Otherwise, it is what the arrow keys have done, or the last grid key.
    func undoLocked(_ session: OpenSession) -> FollowUp? {
        guard session.pendingEffect == nil else { return nil }
        if keyWillClickLocked(session) {
            if let before = session.clickingKey?.gridBefore { session.grid = before }
            session.clickingKey = nil
            session.guidance?.press = nil
            session.repeatProposal = nil
        } else if session.grid.handle(.undo).accepted {
            retireGuidanceLocked(session)
        } else {
            return nil
        }
        session.letterNudgeHold = nil
        // The click key can still be down, but the letters choose again.
        session.lettersNudge = safetyKernel.setLettersNudge(false)
        return nextFrameLocked(session)
    }

    /// Continuous Grid goes from click to click. The grid of a window does not have it.
    func toggleContinuousGridLocked(_ session: OpenSession) -> FollowUp? {
        guard session.window == nil, session.pendingEffect == nil, session.guidance == nil,
              session.clickingKey == nil, session.grid.handle(.toggleContinuousGrid).accepted else { return nil }
        retireCellSearchLocked(session)
        session.lastClick = nil
        return nextFrameLocked(session)
    }

    // MARK: Changing the display

    /// Opens a fresh grid on the next display. Only the chosen action stays.
    func cycleDisplayLocked(_ direction: DisplayCycleDirection, _ session: OpenSession) -> FollowUp? {
        guard session.window == nil, session.pendingEffect == nil, !clickIsDecidedLocked(session),
              let next = session.environment.displaySnapshot.display(after: session.geometry.display, direction)
        else { return nil }
        retireGuidanceLocked(session)
        let replacement = OpenSession(
            token: session.token, environment: session.environment, geometry: OverlayGeometry(display: next))
        replacement.grid = GridEngine(
            pointerSelection: session.grid.pointerSelection, keyMatrix: session.grid.keyMatrix)
        openSession = replacement
        return nextFrameLocked(replacement)
    }
}
