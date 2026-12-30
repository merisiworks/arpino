import Foundation

// Opening a mode with a shortcut, with a tap on a modifier key, or with a key of the open mode.
extension AppRuntime {
    // MARK: Asking for a mode

    /// The person tapped a modifier key. Unlike a shortcut, the app in front got that key too.
    public func handleTap(_ tap: ModifierActivationGesture) {
        guard let moves = lock.withLock({ keyMap?.mode(for: .tap(tap)).map { _ in movesSoFarLocked } })
        else { return }
        let pointer = pointerLocation()
        change {
            keyMap?.mode(for: .tap(tap)).flatMap {
                openingKeyPressedLocked($0, at: placeLocked(pointer, after: moves))
            }
        }
    }

    /// Opens a mode in place of what is open. After a click or a drop that is not done yet, the mode opens as soon as
    /// that is done. Free Mode opens at the suggested control, so it also waits for the one that Tab has asked for.
    func openingKeyPressedLocked(
        _ mode: SessionMode, at place: KeyPlace, waitsFirst: Bool = false
    ) -> FollowUp? {
        // No key may do anything while the person types a password. The open mode closes, also if it still waits for a
        // click or holds a button.
        if openMode != nil, safetyKernel.typingIsProtected() { return cancelSessionLocked() }
        if let session = openSession {
            if meansAMissingControlLocked(.opening(mode)) {
                forgetTypingLocked()
                return .wait
            }
            if mustWaitLocked(.opening(mode), for: session) {
                waiting.add(.opening(mode), at: place, comesFirst: waitsFirst)
                return .wait
            }
            // The button must not come up somewhere on the way.
            if holdsButtonLocked(session) { return .wait }
        }
        if !waitsFirst, !waiting.isEmpty {
            waiting.add(.opening(mode), at: place)
            return .wait
        }
        if mode == .free, let session = openSession, let way = goToChosenLocked(session, pointer: place.point) {
            return way
        }
        return openLocked(mode, at: place.point)
    }

    /// A key holds a mouse button down, or the drag key is about to.
    func holdsButtonLocked(_ session: OpenSession) -> Bool {
        session.drag != nil || session.keyDrag?.isMoving == true
    }

    // MARK: Opening it

    /// Opens a mode in place of what is open. A mode for a whole display opens where the pointer is.
    func openLocked(_ mode: SessionMode, scope: OverlayScope? = nil, at pointer: DesktopPoint?) -> FollowUp? {
        guard let environment else { return nil }
        guard runtimeSnapshot.phase == .ready || runtimeSnapshot.phase == .modeOpen else {
            // While a button may still be down, nothing opens, but the kernel tries again to release it.
            if releaseWarningIsShownLocked { safetyKernel.retryRelease() }
            return nil
        }
        // A label that came too early belongs to the labels of before.
        earlyLabelEnd = 0
        if let session = openSession, session.token.mode == mode, session.keyDrag == nil {
            if let freeMode = session.freeMode {
                freeMode.limit.renew(at: nowNanoseconds())
                return .wait
            }
            if session.quickMode != nil { return findControlsLocked(session) }
        }
        let scope = scope ?? scopeLocked(for: mode)
        if scope == .window, frontWindowProvider == nil { return nil }

        let wasOpen = openSession != nil || windowSearch != nil
        endModeLocked()
        guard let token = safetyKernel.openSession(mode, scope, PointerEffectLease(environment)) else {
            let followUp = wasOpen ? endSessionLocked() : nil
            safetyKernel.forget(waiting.removeAll())
            return followUp
        }
        if scope == .window { return findFrontWindowLocked(for: token, in: environment.displaySnapshot) }
        guard let display = environment.displaySnapshot.display(at: pointer) else { return endSessionLocked() }
        let session = OpenSession(token: token, environment: environment, geometry: OverlayGeometry(display: display))
        openSession = session
        return mode == .free ? beginFreeModeLocked(session, at: pointer) : nextFrameLocked(session)
    }

    /// The key of the grid changes between the whole display and the front window.
    private func scopeLocked(for mode: SessionMode) -> OverlayScope {
        switch mode {
        case .quick: return .window
        case .free: return .display
        case .grid:
            let open = openSession?.token ?? windowSearch?.token
            return open?.mode == .grid && open?.scope == .display ? .window : .display
        }
    }
}
