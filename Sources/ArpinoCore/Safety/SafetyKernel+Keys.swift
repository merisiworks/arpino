import Foundation

// Every key event comes in here. What the kernel remembers about a key must fit what the key really did.
extension SafetyKernel {
    // MARK: Key events

    /// Decides what one key event means and who gets it.
    ///
    /// The decision carries the routing revision at which it was made. An output that it starts is judged against every
    /// key that is routed later.
    func observeInput(_ event: KeyEvent) -> KeyDecision { lock.withLock { observeLocked(event) } }

    func observeWaitingInput(_ event: KeyEvent) -> KeyDecision {
        lock.withLock {
            let key = event.physicalKey, route = keyRoutes[key]
            defer { keyRoutes[key] = route }
            // Arpino has kept this key when it came.
            keyRoutes[key] = .consume
            return observeLocked(event)
        }
    }

    private func observeLocked(_ event: KeyEvent) -> KeyDecision {
        keyEventSequence &+= 1
        let decision = observeInputLocked(event)
        // Whoever uses the keys of the open mode is there, and can let go of a key that no read can check. Any other
        // key says nothing about it.
        if event.isRepeat || decision.intent != .none {
            heldPressLedger.note(event, at: monotonicNowNanoseconds())
        }
        keyRoutes[event.physicalKey] = event.phase == .down ? decision.routing : nil
        return decision.routed(at: routedInput.current)
    }

    func route(_ event: KeyEvent) -> KeyRouting {
        lock.withLock {
            let route = event.isFreshPress ? .consume : keyRoutes[event.physicalKey] ?? .passThrough
            keyRoutes[event.physicalKey] = event.phase == .down ? route : nil
            return route
        }
    }

    func letPass(_ event: KeyEvent) -> KeyDecision {
        lock.withLock {
            forgetPressLocked(event.physicalKey)
            keyOrigins[event.physicalKey] = .session(lastSessionNumber)
            keyRoutes[event.physicalKey] = .passThrough
            lastGuidedMoveRelease = nil
            return .passThrough
        }
    }

    func clickEnds(_ session: SessionToken) -> Bool { lock.withLock { session == sessionOfTheLastClick } }

    func holdsMouseButton(_ key: String) -> Bool { lock.withLock { holdsMouseButtonLocked(key) } }

    func forget(_ events: [KeyEvent]) {
        lock.withLock {
            // Nobody may lose sight of a mouse button. So a key that holds one keeps its press until its release.
            for event in events where !holdsMouseButtonLocked(event.physicalKey) {
                forgetPressLocked(event.physicalKey)
            }
        }
    }

    /// The part that is the same for every key event: what the event proves about an earlier press of its key, then its
    /// route, then what the route means for a button that is held.
    private func observeInputLocked(_ event: KeyEvent) -> KeyDecision {
        let key = event.physicalKey
        if event.phase == .up, keyOrigins[key] == .settled {
            // A check has already read this key as up and applied its release. The late key-up only balances the press.
            forgetPressLocked(key)
            return .consume()
        }

        // A fresh press proves that the key was up, even if its release was hidden, for example while a password field
        // had the keyboard. So whatever its press before began is over, and this press counts as new.
        var releaseOfThatHold: KeyIntent?
        if event.isFreshPress {
            if holdsMouseButtonLocked(key) { return retireRepressedOwnerLocked(by: event) }
            releaseOfThatHold = releaseOfRepressedHoldLocked(key)
            forgetPressLocked(key)
            keyRoutes.removeValue(forKey: key)
        }

        // The release of a key that holds a mouse button grants nothing once its cutoff has passed: no click and no
        // drop. The session ends first, so its button only gets the release that cleanup sends, and this key-up only
        // balances its press.
        let isLateOwnerRelease = event.phase == .up && ownerCutoffHasPassedLocked(key)
        if isLateOwnerRelease { forceFailOpenLocked() }
        // The press that this key-up can end, if its key holds a mouse button.
        let ownerPress = event.phase == .up && heldOwnerKeysLocked().contains(key)
            ? currentHeldPressLocked(key) : nil

        let decision = routeInputLocked(event)
        if event.isFreshPress { keyOrigins[key] = .session(lastSessionNumber) }
        if event.phase == .up { keyOrigins.removeValue(forKey: key) }

        if isLateOwnerRelease { return KeyDecision(routing: decision.routing, intent: .cancel) }
        // A held mouse-button key or drag key and a live scroll direction meet here, whichever came first. The check
        // runs under this lock, so the key counts before a down or a step that is still being prepared reaches its
        // final check: that output is refused, and a button that is already down gets its one release where the pointer
        // is.
        if let session = acceptedSession, let clash = pointerButtonMeetsScrollLocked() {
            failOpenForKeyClashLocked(clash, session: session)
            return KeyDecision(routing: decision.routing, intent: .cancel)
        }
        // This press's own key-up, routed in time and in its own session, is the one release that the down of its click
        // or of its pickup may follow.
        if let ownerPress {
            switch decision.intent {
            case .freeModeButton(_, false), .dragKeyReleased:
                heldPressLedger.markReleased(ownerPress)
                return decision.carrying(ownerPress)
            default:
                break
            }
        }
        // A press without a meaning of its own carries the release of the hold that it has ended.
        if let releaseOfThatHold, decision.intent == .none {
            return KeyDecision(routing: decision.routing, intent: releaseOfThatHold)
        }
        // A held key's down names the exact press that it began, so the runtime can refuse it once that press has
        // ended.
        if let press = heldPressBegunLocked(by: decision, key: key) {
            if event.canBeRead { heldPressLedger.markReadable(press) }
            return decision.carrying(press)
        }
        return decision
    }

    /// True for a key whose press holds a mouse button or will: a held mouse-button key, and the drag key until its own
    /// key-up.
    private func holdsMouseButtonLocked(_ key: String) -> Bool {
        heldOwnerKeysLocked().contains(key) || heldDragPress?.control.key == key
    }

    /// A second press of a key that holds a mouse button: the first release was lost. The old press is never continued
    /// by the new one, even if a check has not read the release yet. The session ends, its button gets the release that
    /// cleanup sends, and the new press starts nothing in Arpino. But it can be the shortcut that locks the Mac, and no
    /// mode keeps that.
    private func retireRepressedOwnerLocked(by event: KeyEvent) -> KeyDecision {
        forceFailOpenLocked()
        let passes = keyMap?.passesInEveryMode(event) == true
        return KeyDecision(routing: passes ? .passThrough : .consume, intent: .cancel)
    }

    /// What the hidden release of a movement, scroll or speed key would have meant. The second press mostly begins the
    /// same hold again, without a second step. If it goes to the app in front, such as an arrow key with Command, the
    /// runtime must still hear of that release.
    private func releaseOfRepressedHoldLocked(_ key: String) -> KeyIntent? {
        acceptedSession == nil ? nil : heldMotionIntentLocked(key).flatMap(Self.releaseOfHeldMotion)
    }

    /// Whatever the last press of this key meant is over. Never called for a key that holds a button now.
    private func forgetPressLocked(_ key: String) {
        keyOrigins.removeValue(forKey: key)
        if heldClickKey?.key == key { heldClickKey = nil }
        heldChoosingKeys.remove(key)
        heldNudgeKeys.remove(key)
        heldDirectionKeys.removeValue(forKey: key)
        heldScrollKeys.removeValue(forKey: key)
        heldButtonKeys.removeValue(forKey: key)
        heldSpeedKeys.removeValue(forKey: key)
        if heldDragPress?.control.key == key { heldDragPress = nil }
    }
}
