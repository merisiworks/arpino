import Foundation

// Quick Mode: typing a label or a name, choosing an area and changing the action.
extension AppRuntime {
    // MARK: Typing

    /// The modifiers count only during a search.
    func quickKeyPressedLocked(
        _ key: String, with modifiers: Set<KeyModifier> = [], _ session: OpenSession
    ) -> FollowUp? {
        guard let quick = session.quickMode, session.pendingEffect == nil, session.geometryIsCurrent
        else { return nil }
        if let clicking = quick.clickingKey {
            // The click comes next. While its key is down, Delete takes it back, and the control stays chosen.
            if key == GridKeys.undo, !clicking.isReleased { quick.clickingKey = nil }
            return nil
        }
        if quick.isSearching { return typeNameLocked(key, modifiers, quick, session) }
        if keyMap?.beginsSearch(key) == true { return searchByNameLocked(quick, session) }
        if quick.isChoosingArea { return chooseAreaLocked(key, session) }
        if quick.typing?.typedTokens.isEmpty != false {
            if key == GridKeys.next { return showAreasLocked(quick, session) }
            if key == GridKeys.undo, quick.area != nil { return findControlsLocked(session) }
            if key == GridKeys.continuousGrid { return keepPickingLocked(quick, session) }
        }
        // Fast typing goes on from the newest text, even if the overlay does not show it yet. Only a click waits for
        // that. But a label means nothing before it has been on screen. The rest of it is then no label either: after a
        // Y that came too early, the S of YS would choose the control with the label S.
        guard quick.labelsWereVisible, !labelWasEarlyLocked, let typing = quick.typing else {
            if keyMap?.isChoosingKey(key) == true {
                earlyLabelEnd = nowNanoseconds().later(by: WindowSearch.pauseOfTheKeys)
            }
            return nil
        }
        guard let next = typing.pressing(key) else { return nil }
        quick.typing = next
        return typedTextChangedLocked(quick, session)
    }

    /// The person types a label that is not there, and can still be typing.
    var labelWasEarlyLocked: Bool { nowNanoseconds() < earlyLabelEnd }

    private func typedTextChangedLocked(_ quick: RuntimeQuickMode, _ session: OpenSession) -> FollowUp {
        quick.status = quickStatusLocked(quick, session)
        safetyKernel.setQuickSearchActive(quick.isSearching, for: session.token)
        return nextFrameLocked(session)
    }

    /// B: the labels stay after a click on a checkbox. That can be said before it is known whether there is one.
    private func keepPickingLocked(_ quick: RuntimeQuickMode, _ session: OpenSession) -> FollowUp? {
        guard quick.typing?.hasCheckBoxes ?? !quick.searchHasEnded, session.environment.capability.clicksAreOn
        else { return nil }
        quick.isContinuous.toggle()
        quick.status = quickStatusLocked(quick, session)
        return nextFrameLocked(session)
    }

    // MARK: Searching by name

    /// The key that begins a search. Somebody who knows the name need not wait for the labels, so the text counts from
    /// the first moment. From now on, no letter chooses a label or an area, and none clicks, also if there is no name.
    private func searchByNameLocked(_ quick: RuntimeQuickMode, _ session: OpenSession) -> FollowUp? {
        let search = QuickModeNameSearch()
        if quick.isChoosingArea { return findControlsLocked(session, for: search) }
        if let typing = quick.typing {
            quick.typing = typing.searching(for: search)
        } else {
            quick.searchWithoutLabels = search
        }
        quick.isContinuous = false
        return typedTextChangedLocked(quick, session)
    }

    private func typeNameLocked(
        _ key: String, _ modifiers: Set<KeyModifier>, _ quick: RuntimeQuickMode, _ session: OpenSession
    ) -> FollowUp? {
        // If there is nothing to search, the overlay says only that. The text counts all the same, because the next
        // controls can have names. See `QuickModeTypingState.pressing`.
        let showsText = quick.typing?.hasNames ?? !quick.searchHasEnded
        if let typing = quick.typing {
            guard let next = typing.pressing(key, with: modifiers) else { return nil }
            quick.typing = next
        } else if let search = quick.searchWithoutLabels {
            if key == GridKeys.undo, search.isEmpty || !showsText {
                quick.searchWithoutLabels = nil
            } else {
                guard let next = search.pressing(key, with: modifiers) else { return nil }
                quick.searchWithoutLabels = next
            }
        }
        // Somebody who types without looking can mean one of the letters that the overlay did not show. So the rest of
        // the word must not count as a label now.
        if !quick.isSearching, !showsText { forgetTypingLocked(namesStillCount: true) }
        return typedTextChangedLocked(quick, session)
    }

    // MARK: Areas

    /// How far down in the window a letter of the areas can stand. The last row moves up if the status would cover its
    /// letters, but they must stay in their areas. Nil if the window is too small for 16 areas.
    func lowestLetterOfTheAreas(_ session: OpenSession) -> Double? {
        let window = session.geometry.targetFrame, fontSize = session.environment.theme.fontSize
        let halfLabel = OverlayQuickHint.Size.regular.height / 2
        var lowest = window.height
        if case .inside(let corner) = OverlayStatusCard.usualPlace(for: session.geometry, fontSize: fontSize) {
            let status = OverlayStatusCard.area(
                for: [QuickModeStatus.choosingArea.statusText()], in: corner, of: window, fontSize: fontSize)
            lowest = status.y - window.y - halfLabel
        }
        let hasRoom = window.width >= 160 && window.height >= 128 && lowest >= window.height * 3 / 4 + halfLabel
        return hasRoom ? lowest : nil
    }

    /// Four times four areas with the keys of the grid. One of them has fewer controls, so their labels are shorter.
    private func showAreasLocked(_ quick: RuntimeQuickMode, _ session: OpenSession) -> FollowUp {
        guard let lowest = lowestLetterOfTheAreas(session) else {
            quick.status = QuickModeStatus.noRoomForAreas
            return nextFrameLocked(session)
        }
        let labels = session.grid.keyMatrix.labels.enumerated().map { index, label in
            OverlayQuickHint(
                text: label,
                position: NormalizedGridPoint(
                    x: (Double(index % 4) + 0.5) / 4,
                    y: min((Double(index / 4) + 0.5) / 4, lowest / session.geometry.targetFrame.height)),
                selected: false)
        }
        let areas = beginQuickModeLocked(session, isChoosingArea: true)
        areas.status = QuickModeStatus.choosingArea
        areas.labels = labels
        return nextFrameLocked(session)
    }

    private func chooseAreaLocked(_ key: String, _ session: OpenSession) -> FollowUp? {
        if key == "Tab" || key == GridKeys.undo { return findControlsLocked(session) }
        guard let index = session.grid.keyMatrix.keys.firstIndex(of: key) else { return nil }
        let area = GridField(column: index % 4, of: 4, row: index / 4, of: 4)
        return findControlsLocked(session, in: session.geometry.desktopRect(of: area.region))
    }

    // MARK: The action

    func cycleQuickActionLocked(_ event: GridEvent, _ session: OpenSession) -> FollowUp? {
        guard let quick = session.quickMode, quick.typing != nil, quick.labelsWereVisible,
              quick.clickingKey == nil, session.pendingEffect == nil,
              let selection = quick.selection.changed(by: event) else { return nil }
        quick.selection = selection
        quick.status = quickStatusLocked(quick, session)
        return nextFrameLocked(session)
    }
}
