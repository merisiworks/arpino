import Foundation

// How a session opens, and what changes in it. `forceFailOpenLocked` ends it.
extension SafetyKernel {
    // MARK: Opening

    func openSession(_ mode: SessionMode, _ scope: OverlayScope, _ lease: PointerEffectLease) -> SessionToken? {
        lock.withLock {
            // What was open is over, even if nothing else can open now. That also releases its buttons.
            let nothingWasOpen = acceptedSession == nil
            if !nothingWasOpen { forceFailOpenLocked() }
            guard mayOpenLocked() else {
                releaseButtonLocked(again: true)
                return nil
            }
            // The runtime reports often only while something is open.
            if nothingWasOpen { renewRuntimeHeartbeatLocked(at: monotonicNowNanoseconds()) }
            lastSessionNumber += 1
            let session = SessionToken(number: lastSessionNumber, mode: mode, scope: scope)
            acceptedSession = session
            pointerEffectLease = lease
            highestArmedPointerRequestGeneration = 0
            freeModeInputActive = mode == .free
            runtimeHeartbeatExposureActive = true
            return session
        }
    }

    /// Whether Arpino listens, the permission is there, every button is up, and macOS protects no input. A press that
    /// is still on its way to macOS counts as a button that is down.
    func mayOpenLocked() -> Bool {
        started && keyMap != nil && !passesEveryKey && !runtimeHeartbeatTripped && hasPermission()
            && dragLifecycle == nil && pointerReleaseDebtIsSettledLocked && protectedInputIsActive?() != true
    }

    // MARK: In a session

    func setQuickSearchActive(_ active: Bool, for session: SessionToken) {
        lock.withLock {
            if active {
                if acceptedSession == session { quickSearchSession = session }
            } else if quickSearchSession == session {
                quickSearchSession = nil
            }
        }
    }

    func setLettersNudge(_ nudge: Bool) -> Bool {
        lock.withLock {
            lettersNudge = nudge && heldClickKey != nil
            return lettersNudge
        }
    }
}
