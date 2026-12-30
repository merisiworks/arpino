import Foundation

// Quick Mode: finding the controls of the front window and labeling them.
extension AppRuntime {
    // MARK: Finding the controls

    /// Begins a search, in one area or in the whole window. The person can be typing a name already.
    ///
    /// - Parameter refusal: Why the last click was not made.
    func findControlsLocked(
        _ session: OpenSession, in area: DesktopRect? = nil, for name: QuickModeNameSearch? = nil,
        after refusal: String? = nil
    ) -> FollowUp {
        let statusBefore = session.quickMode?.status
        let quick = beginQuickModeLocked(session, in: area, for: name)
        quick.refusal = refusal
        let search = { [self] in startSearch(quick.generation) }
        quick.status = quickStatusLocked(quick, session)
        // While someone scrolls, a search follows the other. The overlay need not say each time that it waits.
        return quick.status == statusBefore
            ? FollowUp(work: [search]) : nextFrameLocked(session).afterFrame(search)
    }

    /// The page in front may have moved, because the app got a key or because the page has glided on after a scroll.
    public func pageMayMove() { change { openSession.flatMap(pageMovesLocked) } }

    /// The labels go, and they come back when the page is still. A label that was typed was meant for the old ones, and
    /// so are the next keys of somebody who types on without looking. A name still means the same, so it stays.
    ///
    /// A click on a control that the person has asked for is taken back, because a list can show something else in the
    /// same row now. If it is on its way already, it must not count on its last look: when that comes, the page can be
    /// still again. New labels then come after it.
    func pageMovesLocked(_ session: OpenSession) -> FollowUp? {
        (session.pendingEffect?.permit ?? session.drag?.step?.permit)?.controlMayHaveMoved()
        guard session.pendingEffect == nil else {
            session.quickMode?.pageHasMoved = true
            return nil
        }
        guard let quick = session.quickMode else { return takeBackControlLocked(session) }
        return quick.isChoosingArea ? nil : findControlsAgainLocked(quick, session)
    }

    /// The labels may be wrong now, so new ones come. If the person has asked for a click, that is not made, and the
    /// status says so.
    func findControlsAgainLocked(
        _ quick: RuntimeQuickMode, _ session: OpenSession, after refusal: String? = nil
    ) -> FollowUp {
        let refusal = refusal ?? (quick.clickingKey == nil ? nil : QuickModeStatus.controlChanged)
        // What was typed after the click was meant for what follows it.
        if refusal != nil || quick.labelsWereVisible && !quick.isSearching { forgetTypingLocked(namesStillCount: true) }
        // If the person has begun the next search behind the click, its key waits now.
        let name = quick.nameSearch ?? (nextModeLocked.searchKeys.isEmpty ? quick.searchOfTheClick : nil)
        return findControlsLocked(session, in: quick.area, for: name, after: refusal ?? quick.refusal)
    }

    /// Replaces the search before. What the person has chosen for the next click stays. Of what was typed, only `name`
    /// stays, if the person looks for a name.
    @discardableResult
    func beginQuickModeLocked(
        _ session: OpenSession, in area: DesktopRect? = nil, isChoosingArea: Bool = false,
        for name: QuickModeNameSearch? = nil
    ) -> RuntimeQuickMode {
        quickSessionCount += 1
        let usualPlace = OverlayStatusCard.usualPlace(
            for: session.geometry, fontSize: session.environment.theme.fontSize)
        let quick = RuntimeQuickMode(
            generation: quickSessionCount, area: area, isChoosingArea: isChoosingArea,
            statusPlace: isChoosingArea ? usualPlace : session.quickMode?.statusPlace ?? usualPlace)
        if let before = session.quickMode {
            quick.selection = before.selection
            quick.isContinuous = before.isContinuous && name == nil
            quickModeProvider?.cancel(sessionGeneration: before.generation)
        }
        quick.searchWithoutLabels = name
        safetyKernel.setQuickSearchActive(name != nil, for: session.token)
        session.quickMode = quick
        return quick
    }

    private func startSearch(_ generation: UInt64) {
        guard let provider = quickModeProvider, let (scope, area) = lock.withLock({
            searchedSessionLocked(generation).map { ($0.geometry.display.frame, $0.quickMode?.area) }
        }) else { return }
        provider.discover(sessionGeneration: generation, scope: scope, area: area) { [weak self] result in
            self?.searchEnded(generation, result)
        }
    }

    /// The open session, if it still waits for this search.
    private func searchedSessionLocked(_ generation: UInt64) -> OpenSession? {
        guard let session = openSession, let quick = session.quickMode, quick.generation == generation,
              !quick.searchHasEnded, session.geometryIsCurrent else { return nil }
        return session
    }

    private func searchEnded(_ generation: UInt64, _ result: RuntimeQuickModeDiscovery) {
        guard let labeling = lock.withLock({ () -> QuickModeLabeling? in
            guard let session = searchedSessionLocked(generation), let quick = session.quickMode else { return nil }
            return QuickModeLabeling(
                generation: generation, area: quick.area, geometry: session.geometry,
                alphabet: session.grid.keyMatrix.hintAlphabet, status: quickWordsLocked(quick, session),
                statusPlace: quick.statusPlace, fontSize: session.environment.theme.fontSize,
                nameGuard: QuickModeNameGuard { [safetyKernel] in !safetyKernel.typingIsProtected() })
        }) else { return }
        // Arranging the labels takes a while, so the lock is free meanwhile.
        let outcome = labeling.outcome(of: result)
        change {
            guard let session = searchedSessionLocked(generation), let quick = session.quickMode else { return nil }
            switch outcome {
            case .labels(let layout):
                quick.searchHasEnded = true
                showLabelsLocked(layout, quick, session)
            case .nothing(let reason):
                quick.searchHasEnded = true
                quick.reasonWithoutLabels = reason
                quick.status = quickStatusLocked(quick, session)
            case .otherWindow:
                return session.windowSearch.map { windowChangedLocked($0) }
            case .typingIsProtected:
                return cancelSessionLocked()
            }
            return nextFrameLocked(session)
        }
    }

    private func showLabelsLocked(
        _ layout: QuickModeLayout, _ quick: RuntimeQuickMode, _ session: OpenSession
    ) {
        quick.typing = quick.searchWithoutLabels.map(layout.typing.searching) ?? layout.typing
        quick.searchWithoutLabels = nil
        quick.labels = layout.labels
        quick.statusPlace = layout.statusPlace
        if !layout.typing.hasCheckBoxes { quick.isContinuous = false }
        quick.status = quickStatusLocked(quick, session)
    }

    // MARK: On the overlay

    func quickWordsLocked(_ quick: RuntimeQuickMode, _ session: OpenSession) -> QuickModeStatus {
        QuickModeStatus(
            actionKeys: session.environment.settings.actionKeys,
            clicksAreOn: session.environment.capability.clicksAreOn, action: quick.selection.action,
            isContinuous: quick.isContinuous, isInArea: quick.area != nil,
            hasRoomForGrid: session.geometry.targetFrame.hasRoomForGrid,
            hasRoomForAreas: lowestLetterOfTheAreas(session) != nil, refusal: quick.refusal)
    }

    func quickStatusLocked(_ quick: RuntimeQuickMode, _ session: OpenSession) -> [OverlayStatusFragment] {
        let words = quickWordsLocked(quick, session)
        let status = if let typing = quick.typing {
            words.fragments(for: typing)
        } else if let reason = quick.reasonWithoutLabels {
            quick.isSearching ? QuickModeStatus.nothingToSearch(reason.rawValue) : words.nothing(reason)
        } else {
            quick.searchWithoutLabels.map(QuickModeStatus.loadingNames) ?? words.loading
        }
        return words.withRefusal(status)
    }

    /// Quick Mode as the next frame shows it. Nil in the other modes.
    func quickAnnotationLocked(_ session: OpenSession) -> OverlayQuickModeAnnotation? {
        guard let quick = session.quickMode else { return nil }
        return OverlayQuickModeAnnotation(
            statusFragments: quick.status, hints: quickHintsLocked(quick), statusPlace: quick.statusPlace,
            showsAreas: quick.isChoosingArea,
            nameGuard: quick.typing.flatMap { $0.search != nil && $0.hasNames ? $0.nameGuard : nil })
    }

    private func quickHintsLocked(_ quick: RuntimeQuickMode) -> [OverlayQuickHint] {
        guard let typing = quick.typing else { return quick.isChoosingArea ? quick.labels : [] }
        let visible = Set(typing.visibleHints.map(\.candidate.token))
        let selected = typing.selectedHint?.candidate.token
        return zip(typing.catalog.hints, quick.labels).compactMap { hint, label in
            guard visible.contains(hint.candidate.token) else { return nil }
            var label = label
            label.selected = hint.candidate.token == selected
            return label
        }
    }
}

/// Turns what a search has found into labels, and finds a place for each of them.
private struct QuickModeLabeling {
    let generation: UInt64
    let area: DesktopRect?
    let geometry: OverlayGeometry
    let alphabet: QuickModeAlphabet
    let status: QuickModeStatus
    let statusPlace: OverlayStatusCard.Place
    let fontSize: Double
    let nameGuard: QuickModeNameGuard

    enum Outcome {
        case labels(QuickModeLayout)
        case nothing(QuickModeWithoutLabels)
        case otherWindow
        case typingIsProtected
    }

    func outcome(of result: RuntimeQuickModeDiscovery) -> Outcome {
        switch result {
        case .complete(let request): labels(for: request)
        case .empty: .nothing(area == nil ? .noControls : .noControlsInArea)
        case .noLabelableControls: .nothing(.allCovered)
        case .incomplete: .nothing(.incomplete)
        case .windowChanged, .cancelled: .otherWindow
        case .typingIsProtected: .typingIsProtected
        }
    }

    private func labels(for request: QuickModeCatalogRequest) -> Outcome {
        // The search has looked for the front window itself.
        guard request.scope == geometry.targetFrame else { return .otherWindow }
        guard request.sessionGeneration == generation, case .success(let typing) = QuickModeTypingState.begin(
            request, alphabet: alphabet, nameGuard: nameGuard),
            typing.catalog.hints.allSatisfy({ area?.contains($0.advisoryActionPoint) ?? true })
        else { return .nothing(.notLabeled) }
        let layout = QuickModeLayout(
            of: typing, in: geometry, statusPlace: statusPlace, fontSize: fontSize, statusTexts: status.texts)
        // One refusal is final, so this also knows whether a name is missing from the start.
        guard nameGuard.permits() else { return .typingIsProtected }
        return layout.map { .labels($0) } ?? .nothing(.noRoom)
    }
}
