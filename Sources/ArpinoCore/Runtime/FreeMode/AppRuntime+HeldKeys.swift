import Foundation

// The keys that a person holds down in Free Mode. macOS can hide a release, for example while a password field has the
// keyboard. So nothing moves, scrolls or stays pressed only because a key once went down.

/// The next check of the held keys.
final class HeldKeyCheck: Sendable {
    let session: SessionToken
    let dueNanoseconds: UInt64
    let timer = CancellableWork()

    init(session: SessionToken, dueNanoseconds: UInt64) {
        self.session = session
        self.dueNanoseconds = dueNanoseconds
    }
}

/// The keys that an output depends on, as the kernel knows them.
enum NamedKeys {
    /// They are down, and the kernel checks them again right before the output. Nil if it depends on no key.
    case held(RuntimeHeldInputAuthorization?)
    case notHeld

    init(_ decision: HeldInputAuthorizationDecision) {
        self = switch decision {
        case .authorized(let keys): .held(keys)
        case .notHeld: .notHeld
        case .sessionInactive: .held(nil)  // The kernel refuses the output itself.
        }
    }
}

extension AppRuntime {
    // MARK: Checking

    /// A held key is read again after this time at the latest.
    static let heldKeyCheckNanoseconds: UInt64 = 50_000_000
    /// After so many checks in a row that could not read the keys, the mode closes.
    static let unreadableKeyCheckLimit = 3

    /// Sets the next check, as long as the session depends on a key. It comes even if nothing moves, for example while
    /// a drag rests. If a key was already read as up, its check comes earlier: as soon as the time for its release is
    /// over.
    func armHeldKeyCheck(
        for token: SessionToken, within nanoseconds: UInt64 = heldKeyCheckNanoseconds
    ) {
        // The kernel's clock names the moment, so the way to the timer does not make it later.
        guard let deadline = safetyKernel.heldInputCheckDeadline(for: token, periodicNanoseconds: nanoseconds)
        else { return }
        let next = HeldKeyCheck(session: token, dueNanoseconds: deadline.dueNanoseconds)
        var replaced: HeldKeyCheck?
        let isNeeded = lock.withLock { () -> Bool in
            guard openSession?.token == token else { return false }
            if let pending = heldKeyCheck, pending.session == token, pending.dueNanoseconds <= next.dueNanoseconds {
                return false
            }
            replaced = heldKeyCheck
            heldKeyCheck = next
            return true
        }
        guard isNeeded else { return }
        #if DEBUG
        runTestHook(\.willArmHeldKeyCheck)
        #endif
        next.timer.add(timers.heldKeys.schedule(until: deadline) { [weak self] in self?.heldKeyCheckFired(next) })
        // Only now, so that there is a timer at every moment.
        replaced?.timer.cancel()
    }

    private func heldKeyCheckFired(_ check: HeldKeyCheck) {
        let isNeeded = lock.withLock { () -> Bool in
            // This can also be the timer that a newer check is just replacing. Then the check of now serves both.
            if let pending = heldKeyCheck, pending.session == check.session {
                pending.timer.cancel()
                heldKeyCheck = nil
            }
            return openSession?.token == check.session
        }
        guard isNeeded else { return }
        switch checkHeldKeys(for: check.session) {
        case .confirmed:
            lock.withLock { openSession?.unreadableKeyChecks = 0 }
        case .deferred:
            // As long as no key can be read, nothing shows that one is still down.
            change {
                guard let session = openSessionLocked(check.session) else { return nil }
                session.unreadableKeyChecks += 1
                return session.unreadableKeyChecks < Self.unreadableKeyCheckLimit ? nil : cancelSessionLocked()
            }
            armHeldKeyCheck(for: check.session, within: Self.heldKeyCheckNanoseconds / 5)
        case .endsSession:
            break
        }
    }

    /// Reads all held keys and lets go of those that are up, as if their releases had come.
    func checkHeldKeys(for token: SessionToken) -> HeldInputConfirmation {
        let result = safetyKernel.confirmHeldInput(for: token)
        if result == .endsSession {
            cancelSession(token)
            return result
        }
        if result == .confirmed { releaseUnsupportedKeys(in: token) }
        armHeldKeyCheck(for: token)
        return result
    }

    /// Free Mode holds only what a press supports. The kernel can end a press before its key event has been handled
    /// here.
    private func releaseUnsupportedKeys(in token: SessionToken) {
        let releases = lock.withLock { () -> [FreeModeKey] in
            guard let held = openSessionLocked(token)?.freeMode?.keys,
                  let supported = safetyKernel.heldContributions(for: token) else { return [] }
            return held.heldDirections.subtracting(supported.directions).map { .direction($0) }
                + held.heldScrollDirections.subtracting(supported.scrollDirections).map { .scroll($0) }
                + held.heldSpeedModifiers.subtracting(supported.speeds).map { .speed($0) }
        }
        for key in releases {
            change {
                openSessionLocked(token).map {
                    changeFreeModeKeyLocked(FreeModeKeyChange(key: key, isHeld: false), $0)
                }
            }
        }
    }

    // MARK: Naming

    /// Names the presses that an output depends on: the one that holds its button, and those that move or scroll.
    func nameKeysLocked(
        _ session: OpenSession, owner: HeldOwnerQuery? = nil, motion: HeldContributions = HeldContributions()
    ) -> NamedKeys {
        if owner == nil, motion == HeldContributions() { return .held(nil) }
        return NamedKeys(safetyKernel.heldInputAuthorization(for: session.token, owner: owner, motion: motion))
    }
}
