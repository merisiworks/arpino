import Foundation

// Closing a mode.
extension AppRuntime {
    /// The open session, if it is still this one.
    func openSessionLocked(_ token: SessionToken) -> OpenSession? {
        openSession?.token == token ? openSession : nil
    }

    /// Closes the session, or whatever is open.
    func cancelSession(_ token: SessionToken? = nil) {
        change { cancelSessionLocked(token) }
    }

    /// The same under the lock. Nil if the session is not open any more. One that still waits for its window closes the
    /// same way.
    func cancelSessionLocked(_ token: SessionToken? = nil, reason: ClosingReason? = nil) -> FollowUp? {
        guard let open = windowSearch?.token ?? openSession?.token, token == nil || token == open else { return nil }
        return endSessionLocked(reason: reason)
    }

    /// The ordinary end of a mode. Arpino is ready again, and with a reason a note says why the mode closed.
    ///
    /// `afterAction` is true if the click or the drop is done that closes the mode. A mode that the person has asked
    /// for since then opens now.
    func endSessionLocked(reason: ClosingReason? = nil, afterAction: Bool = false) -> FollowUp {
        if safetyKernel.claimRuntimeHeartbeatWatchdogTrip() {
            return stopLocked(.unavailable(.runtimeHeartbeatStalled))
        }
        // Only the kernel knows whether keys have closed Free Mode.
        let clash = openSession.flatMap { safetyKernel.takeFreeModeKeyClash(for: $0.token) }
        let reason = clash.map(ClosingReason.keyClash) ?? reason
        let hide = closeLocked(keepingNextMode: afterAction)
        // The mode has closed by itself, so the person can still be typing for it.
        if reason != nil { ignoreNextKeysLocked() }
        runtimeSnapshot = RuntimeSnapshot(phase: .ready)
        return FollowUp(hide: hide, status: prepareStatusLocked(reason.map(RuntimeStatus.modeClosed) ?? .ready))
    }

    /// Closes the open mode, or the search for its window. The keys that wait lose their meaning. Returns the number
    /// that hides the overlay.
    func closeLocked(keepingNextMode: Bool = false) -> UInt64? {
        endModeLocked()
        safetyKernel.forceFailOpen()
        safetyKernel.forget(keepingNextMode ? waiting.removeKeysBeforeOpening() : waiting.removeAll())
        return frames.end()
    }

    /// Ends what belongs to the open mode. The kernel's session and the overlay are left, because another mode can take
    /// their place.
    func endModeLocked() {
        windowSearch?.work.cancel()
        windowSearch = nil
        guard let session = openSession else { return }
        session.freeMode?.stopTimers()
        if let quick = session.quickMode { quickModeProvider?.cancel(sessionGeneration: quick.generation) }
        session.window?.cancel()
        session.windowSearch?.work.cancel()
        retireGuidanceLocked(session)
        openSession = nil
    }

    /// The person pressed a button of the mouse, so they no longer aim with Arpino. This closes what is open. A drag
    /// ends too, and its item drops where it is, because the mouse would take it somewhere else.
    public func mouseButtonPressed() { cancelSession() }

    /// The person has pressed Command-Tab, or a key in the top row of an Apple keyboard that opens Spotlight, the Apps
    /// view or dictation. This closes what is open, so that the next keys go there. A drag goes on, because its item
    /// can go to another app. While the person still chooses the item, nothing is held yet. Once a button key of Free
    /// Mode is up, nothing is held any more, although the button can still be on its way up.
    func personGoesElsewhere() {
        change {
            guard let session = openSession else { return cancelSessionLocked() }
            let itemIsHeld = holdsButtonLocked(session) && session.drag?.releaseRequested != true
            return itemIsHeld ? nil : takeClickBackLocked(session) ?? cancelSessionLocked()
        }
    }
}

extension PointerEffectLease {
    /// The kernel refuses every effect that belongs to other displays, settings or permissions than these.
    init(_ environment: RuntimeEnvironment) {
        self.init(
            configurationGeneration: environment.configurationGeneration,
            displayGeneration: environment.displaySnapshot.generation,
            capabilityGeneration: environment.capability.generation)
    }
}
