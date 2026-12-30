import Foundation

// The front window: finding it for its grid or for Quick Mode, and what happens when it changes.

/// The search for the front window. While a mode is open in that window, the search still tells when it changes.
final class WindowSearch: Sendable {
    /// The kernel's session is open already and keeps the keys.
    let token: SessionToken
    /// Since when the person has been waiting for the mode. If the window changes before the mode is in use, the next
    /// search has the same start.
    let start: UInt64
    /// The person was typing a name for Quick Mode when the window before went away. The search stays open in the next
    /// one, so that the rest of the name cannot choose a label there.
    let nameSearch: QuickModeNameSearch?
    let work = CancellableWork()

    /// Nobody waits longer than this for a mode that is not in use yet, also if the window goes on changing.
    static let longestWait: UInt64 = 2_000_000_000
    /// After a change of the window or of its labels, a key counts again when no other one has come for so long.
    static let pauseOfTheKeys: UInt64 = 400_000_000

    init(token: SessionToken, start: UInt64, nameSearch: QuickModeNameSearch?) {
        self.token = token
        self.start = start
        self.nameSearch = nameSearch
    }
}

extension AppRuntime {
    // MARK: Finding it

    /// Finds the front window and then opens the mode in it. Until then, no mode is open, and the keys wait.
    func findFrontWindowLocked(
        for token: SessionToken, in displays: DisplaySnapshot, since start: UInt64? = nil,
        keepsOverlay: Bool = false, nameSearch: QuickModeNameSearch? = nil
    ) -> FollowUp {
        let now = nowNanoseconds(), start = start ?? now, end = start.later(by: WindowSearch.longestWait)
        guard now < end else { return endSessionLocked(reason: .window(.unavailable)) }
        let search = WindowSearch(token: token, start: start, nameSearch: nameSearch), time = end - now
        windowSearch = search
        runtimeSnapshot = RuntimeSnapshot(phase: .ready)
        return FollowUp(hide: keepsOverlay ? nil : frames.end(), work: [{ [self] in
            search.work.add(timers.limits.schedule(afterNanoseconds: time) { [weak self] in
                self?.windowFound(.failure(.unavailable), by: search)
            })
            guard let frontWindowProvider else { return }
            search.work.add(frontWindowProvider.acquire(
                in: displays, within: time,
                invalidated: { [weak self] in self?.windowChanged(search) },
                completion: { [weak self] result in
                    if let self { return windowFound(result, by: search) }
                    try? result.get().cancel()
                }))
        }])
    }

    private func windowFound(_ result: Result<any RuntimeWindow, RuntimeWindowFailure>, by search: WindowSearch) {
        var unused = try? result.get()
        change {
            guard windowSearch === search, let environment else { return nil }
            switch result {
            case .failure(let reason):
                return endSessionLocked(reason: .window(reason))
            case .success(let window) where !window.isCurrent:
                return windowChangedLocked(search)
            case .success(let window) where search.token.mode == .grid && !window.geometry.targetFrame.hasRoomForGrid:
                return endSessionLocked(reason: .window(.tooSmall))
            case .success(let window):
                unused = nil
                if window.isReplacement, !waiting.isEmpty { forgetTypingLocked() }
                windowSearch = nil
                let session = OpenSession(
                    token: search.token, environment: environment, geometry: window.geometry, window: window,
                    windowSearch: search)
                openSession = session
                return search.token.mode == .quick
                    ? findControlsLocked(session, for: search.nameSearch) : nextFrameLocked(session)
            }
        }
        unused?.cancel()
    }

    // MARK: Losing it

    /// The window has moved, changed or closed, or another one is in front.
    private func windowChanged(_ search: WindowSearch) {
        change {
            guard windowSearch === search || openSession?.windowSearch === search else { return nil }
            if let session = openSession {
                // Nobody has asked for a move that goes by itself, so nothing waits for its end.
                dropAutomaticMoveLocked(session)
                // The change can come from a click that has begun. Its end looks at the window again.
                if session.pendingEffect != nil {
                    return closeBeforeThePressLocked(session, reason: windowChangeLocked(session))
                }
            }
            return windowChangedLocked(search)
        }
    }

    /// The mode goes along with the front window: it opens there as if the person had just asked for it. What was typed
    /// so far was meant for the window before. So was a click or a drag, and that ends the mode.
    func windowChangedLocked(_ search: WindowSearch) -> FollowUp {
        guard let environment else { return endSessionLocked() }
        let session = openSession, wasInUse = session?.isInUse == true
        if let session, session.keyDrag != nil || actionComesFirstLocked(session) {
            return endSessionLocked(reason: windowChangeLocked(session))
        }
        if wasInUse || waiting.beginsWithAKey { forgetTypingLocked() }
        // If the overlay says that the controls are loading, it goes on saying so.
        let isLoading = session.map { $0.quickMode?.isLoading == true } ?? true
        let nameSearch = session == nil ? search.nameSearch : session?.quickMode?.nameSearch?.withoutText()
        endModeLocked()
        return findFrontWindowLocked(
            for: search.token, in: environment.displaySnapshot, since: wasInUse ? nil : search.start,
            keepsOverlay: isLoading, nameSearch: nameSearch)
    }

    /// Why the mode closes with a click or a drag that its window has refused.
    func windowChangeLocked(_ session: OpenSession) -> ClosingReason {
        session.keyDrag == nil ? .clickCancelledByWindowChange : .dragEndedByWindowChange
    }
}
