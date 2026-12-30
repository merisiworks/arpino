import Foundation

// What happens on a suggested control: its click, the next one, and another search.
extension AppRuntime {
    // MARK: Acting on it

    /// The pointer goes to the control and does what was asked for there. Nil if there is nothing to do, or until the
    /// overlay shows the control.
    func actOnControlLocked(_ session: OpenSession) -> FollowUp? {
        guard canActLocked(session), case .acting(let control, let purpose) = session.guidance?.phase
        else { return nil }
        let target = targetLocked(control, session)
        return switch purpose {
        case .move(let release):
            sendLocked(
                .moveOnly(target: control.target), then: .continueGuidedSelection(release), in: session, on: target)
        case .click(let action, let modifiers):
            sendLocked(
                PointerEffectPlan(action, at: control.target), in: session, modifiers: modifiers, on: target)
        case .freeMode:
            sendLocked(.moveOnly(target: control.target), then: .openFreeMode, in: session, on: target)
        }
    }

    func targetLocked(_ control: GuidedTargetProposal, _ session: OpenSession) -> OutputTarget {
        OutputTarget(window: session.window, control: guidedTargetProvider?.checks(for: control))
    }

    /// The page can have moved while a click on a control is asked for. The same place can show something else now, so
    /// the click is taken back. Nil if there is none.
    func takeBackControlLocked(_ session: OpenSession) -> FollowUp? {
        guard let guidance = session.guidance, guidance.press != nil || guidance.isDecided else { return nil }
        return controlIsGoneLocked(.changed, session)
    }

    /// The suggestion no longer holds. What the person has typed after it was meant for a mode that was to follow, so
    /// it does not count.
    func controlIsGoneLocked(_ state: OverlayGuidanceState, _ session: OpenSession) -> FollowUp {
        forgetTypingLocked()
        if session.guidance?.query.kind == .wholeCell { return backToCellLocked(session, after: state) }
        session.guidance?.press = nil
        session.guidance?.offer(.settled(state))
        return nextFrameLocked(session)
    }

    // MARK: Going on

    /// Tab: the next control. It can come before the controls are found. Then the search begins at once, even if the
    /// key before is still down. A click key after Tab means that next control, so it waits until the overlay shows it.
    func cycleChoiceLocked(reverse: Bool, _ session: OpenSession) -> FollowUp? {
        let step = reverse ? -1 : 1
        if let cell = session.guidedCell {
            session.guidedCell?.choice = (cell.choice ?? 0) + step
            return cell.isSearched ? nil : searchCellLocked(cell, session, nil)
        }
        guard let guidance = session.guidance else { return searchAgainLocked(from: reverse ? -1 : 0, session) }
        guard guidance.press == nil else { return nil }
        switch guidance.phase {
        case .awaitingRelease, .searching:
            session.guidance?.choice += step
            session.guidance?.choiceIsEarly = true
            return guidance.phase == .searching ? nil : searchNowLocked(guidance.query, session)
        case .proposed:
            if !guidance.isSeen { session.guidance?.choiceIsEarly = true }
            guard let choices = guidance.choices else { return nil }
            let next = choices.place(of: guidance.choice + step)
            session.guidance?.choice = next
            session.guidance?.phase = .proposed(choices[next])
            return nextFrameLocked(session)
        case .settled: return searchAgainLocked(from: reverse ? -1 : 0, session)
        case .acting: return nil
        }
    }

    /// Nothing is outlined and nothing is searched any more: there was no control, or the person has gone back to the
    /// small grid. So Tab searches again what is chosen, also while Guided is off. It begins with the first control,
    /// and Shift-Tab with the last one.
    private func searchAgainLocked(from choice: Int, _ session: OpenSession) -> FollowUp? {
        let grid = session.grid.snapshot, last = session.guidance?.query
        guard session.pendingEffect == nil, session.clickingKey == nil, !grid.isContinuous,
              last != nil || grid.stage == .cellSelected || grid.stage == .resolved,
              let query = makeQueryLocked(
                  session, last?.kind ?? (grid.stage == .cellSelected ? .wholeCell : .automatic),
                  at: session.grid.clickSpot, in: last?.area ?? chosenPartLocked(session)) else { return nil }
        if query.kind == .wholeCell {
            // The overlay stays as it is until the answer comes.
            let cell = RuntimeGuidedCell(query: query, choice: choice)
            session.guidedCell = cell
            session.guidance?.missingControlEnd = nil
            return searchCellLocked(cell, session, nil)
        }
        retireGuidanceLocked(session)
        session.guidance = RuntimeGuidance(query: query, phase: .searching, choice: choice, choiceIsEarly: true)
        return searchNowLocked(query, session)
    }

    /// Whether Tab has asked for a control that the overlay does not show yet.
    func controlIsAwaitedLocked(_ session: OpenSession) -> Bool {
        session.guidedCell?.choice != nil || session.guidance?.isAwaited == true
    }

    /// C: looks for a control around the middle of what is chosen so far, also beyond the chosen cell. It works even if
    /// Guided is off, and it never clicks.
    func assistKeyLocked(_ session: OpenSession) -> FollowUp? {
        let grid = session.grid.snapshot
        guard guidedTargetProvider != nil, session.geometryIsCurrent, session.pendingEffect == nil, !grid.isContinuous
        else { return nil }
        if let guidance = session.guidance {
            if guidance.press != nil { return nil }
            switch guidance.phase {
            case .proposed, .settled: break
            // The last grid key has begun a search too, and C asks for more. But a second C asks for nothing new.
            case .awaitingRelease, .searching: if guidance.query.kind == .manual { return nil }
            case .acting: return nil
            }
        }
        // While Guided is off, the last grid key can still be down. Then it no longer clicks, and its release begins
        // the search. A click key has decided already.
        guard session.clickingKey == nil || !session.grid.isTaken, let spot = grid.reticle,
              let query = wideQueryLocked(session, around: spot) else { return nil }
        retireGuidanceLocked(session)
        session.grid.take()
        return searchLocked(query, session)
    }

    /// Searches at once, or as soon as the key that chose the spot is up.
    func searchLocked(_ query: GuidedTargetQuery, _ session: OpenSession) -> FollowUp {
        let key = session.clickingKey?.key
        session.clickingKey = nil
        session.guidance = RuntimeGuidance(query: query, phase: key == nil ? .searching : .awaitingRelease, key: key)
        return nextFrameLocked(session).afterFrame { [self] in
            if key == nil { search(query) }
        }
    }

    /// The key that chose the spot need not come up any more.
    func searchNowLocked(_ query: GuidedTargetQuery, _ session: OpenSession) -> FollowUp {
        session.guidance?.phase = .searching
        return nextFrameLocked(session).afterFrame { [self] in search(query) }
    }

    /// Takes the middle of the chosen cell, as a click key does. False while such a key is down.
    func chooseCenterLocked(_ session: OpenSession) -> Bool {
        guard session.clickingKey == nil else { return false }
        session.grid.take()
        return true
    }
}
