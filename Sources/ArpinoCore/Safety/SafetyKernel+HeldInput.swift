import Foundation

// Keys that a person holds to move, scroll or press a button.
//
// macOS can hide a release. So the kernel also reads each of these keys itself: before each step, and at intervals as
// long as one of them is held. `HeldInput.swift` has the types.
extension SafetyKernel {
    /// `probe` says whether the keyboard has this key down now.
    public func setKeyStateProbe(_ probe: @escaping @Sendable (String) -> Bool) {
        lock.withLock { keyIsDown = probe }
    }

    /// A key that holds a button reads as up a moment before its key-up arrives. If the key-up comes within this time,
    /// it clicks or drops as usual. If not, the release was hidden, and it means nothing. The kernel's own clock
    /// decides, not the time that macOS put on the event.
    static let ownerReleaseGraceNanoseconds: UInt64 = 30_000_000

    /// How long a held key counts that no read can check, if nobody uses a key of the open mode and it does not repeat
    /// itself.
    static let longestSilenceNanoseconds: UInt64 = 10_000_000_000

    // MARK: The current presses

    /// The keys that hold a button: a mouse-button key, or the drag key if it must stay held.
    func heldOwnerKeysLocked() -> Set<String> {
        var keys = Set(heldButtonKeys.keys)
        if let press = heldDragPress, press.control.gesture == .hold { keys.insert(press.control.key) }
        return keys
    }

    /// Every key whose release must not be missed.
    private func watchedKeysLocked() -> Set<String> {
        heldOwnerKeysLocked().union(heldDirectionKeys.keys).union(heldScrollKeys.keys).union(heldSpeedKeys.keys)
    }

    func reviseHeldPressesLocked<Value: Equatable>(from old: [String: Value], to new: [String: Value]) {
        for (key, value) in new where old[key] != value { beginHeldPressLocked(key) }
        publishHeldPressesLocked()
    }

    /// Gives this press of the key its own number, so that it is never mistaken for an earlier press.
    func beginHeldPressLocked(_ key: String) {
        lastHeldPressRevision &+= 1
        heldPressRevisions[key] = lastHeldPressRevision
    }

    func publishHeldPressesLocked() {
        let keys = watchedKeysLocked().union(heldDragPress.map { [$0.control.key] } ?? [])
        heldPressRevisions = heldPressRevisions.filter { keys.contains($0.key) }
        heldPressLedger.publish(heldPressRevisions)
    }

    func currentHeldPressLocked(_ key: String) -> HeldPress? {
        guard watchedKeysLocked().contains(key) || heldDragPress?.control.key == key,
              let revision = heldPressRevisions[key] else { return nil }
        return HeldPress(key: key, revision: revision)
    }

    /// The current press of this key, unless a check has read the key as up.
    func liveHeldPressLocked(_ key: String) -> HeldPress? {
        guard let press = currentHeldPressLocked(key), heldPressLedger.isLive(press) else { return nil }
        return press
    }

    /// What the press of this movement, scroll or speed key meant.
    func heldMotionIntentLocked(_ key: String) -> KeyIntent? {
        if let direction = heldDirectionKeys[key] { return .freeModeDirection(direction, isHeld: true) }
        if let direction = heldScrollKeys[key] { return .freeModeScrollDirection(direction, isHeld: true) }
        if let speed = heldSpeedKeys[key] { return .freeModeSpeed(speed, isHeld: true) }
        return nil
    }

    /// What the release of such a key means.
    static func releaseOfHeldMotion(_ hold: KeyIntent) -> KeyIntent? {
        switch hold {
        case .freeModeDirection(let direction, true): .freeModeDirection(direction, isHeld: false)
        case .freeModeScrollDirection(let direction, true): .freeModeScrollDirection(direction, isHeld: false)
        case .freeModeSpeed(let speed, true): .freeModeSpeed(speed, isHeld: false)
        default: nil
        }
    }

    /// Whether the time for this key's own release is over. The clock is read after the limit. Otherwise a limit that
    /// another check notes in between could look passed too early.
    func ownerCutoffHasPassedLocked(_ key: String) -> Bool {
        guard heldOwnerKeysLocked().contains(key), let press = currentHeldPressLocked(key),
              let cutoff = heldPressLedger.cutoff(press) else { return false }
        return monotonicNowNanoseconds() >= cutoff
    }

    /// The press that this decision began, if it still stands.
    func heldPressBegunLocked(by decision: KeyDecision, key: String) -> HeldPress? {
        switch decision.intent {
        case .freeModeDirection(_, true), .freeModeScrollDirection(_, true),
             .freeModeSpeed(_, true), .freeModeButton(_, true), .dragKeyPressed:
            currentHeldPressLocked(key)
        default:
            nil
        }
    }

    /// Whether the key was pressed in the present session, not in an earlier one.
    func wasPressedInSessionLocked(_ key: String) -> Bool {
        keyOrigins[key] == .session(lastSessionNumber)
    }

    // MARK: What the keys permit

    func isHeldPressCurrent(_ press: HeldPress, session: SessionToken) -> Bool {
        lock.withLock { acceptedSession == session && liveHeldPressLocked(press.key) == press }
    }

    func heldContributions(for session: SessionToken) -> HeldContributions? {
        lock.withLock { acceptedSession == session ? heldContributionsLocked() : nil }
    }

    func heldContributionsLocked() -> HeldContributions {
        func supported<Value: Hashable>(_ keys: [String: Value]) -> Set<Value> {
            Set(keys.filter { liveHeldPressLocked($0.key) != nil }.values)
        }
        return HeldContributions(directions: supported(heldDirectionKeys), scrollDirections: supported(heldScrollKeys),
                                 speeds: supported(heldSpeedKeys))
    }

    func heldInputAuthorization(
        for session: SessionToken, owner: HeldOwnerQuery?, motion: HeldContributions
    ) -> HeldInputAuthorizationDecision {
        lock.withLock {
            guard acceptedSession == session else { return .sessionInactive }
            guard let directions = livePressesLocked(for: motion.directions, in: heldDirectionKeys),
                  let scrolls = livePressesLocked(for: motion.scrollDirections, in: heldScrollKeys),
                  let speeds = livePressesLocked(for: motion.speeds, in: heldSpeedKeys),
                  motionIsWhatTheKeysAskForLocked(motion) else { return .notHeld }
            var ownerPress: HeldPress?
            var ownerMayBeUp = false
            if let owner {
                ownerPress = ownerPressLocked(owner)
                guard ownerPress != nil else { return .notHeld }
                ownerMayBeUp = switch owner {
                case .buttonKey(_, let mayBeUp), .dragKey(_, let mayBeUp): mayBeUp
                }
            }
            return .authorized(RuntimeHeldInputAuthorization(
                owner: ownerPress, ownerMayBeUp: ownerMayBeUp, motion: directions + scrolls + speeds,
                routedAt: routedInput.current, ledger: heldPressLedger, keyIsDown: keyIsDown,
                now: monotonicNowNanoseconds))
        }
    }

    /// A step is only for the direction and the speed that the keys ask for now. The runtime may not have heard of the
    /// newest key yet. From here on, every change of these keys refuses the step by itself (`FreeModeStep`).
    private func motionIsWhatTheKeysAskForLocked(_ motion: HeldContributions) -> Bool {
        if !motion.scrollDirections.isEmpty, FreeModeVector(held: motion.scrollDirections) != effectiveScrollVector {
            return false
        }
        if !motion.directions.isEmpty, motion.directions != Set(heldDirectionKeys.values) { return false }
        return motion.directions.isEmpty && motion.scrollDirections.isEmpty
            || motion.speeds == Set(heldSpeedKeys.values)
    }

    /// The presses that hold these directions or speeds, or nil if one of them is not held.
    private func livePressesLocked<Value: Hashable>(
        for values: Set<Value>, in keys: [String: Value]
    ) -> [HeldPress]? {
        var presses: [HeldPress] = []
        for value in values {
            let held = keys.keys.sorted().filter { keys[$0] == value }.compactMap(liveHeldPressLocked)
            guard !held.isEmpty else { return nil }
            presses += held
        }
        return presses
    }

    /// The press that holds the button. The key of a click can be up already, if its own release came in time.
    private func ownerPressLocked(_ owner: HeldOwnerQuery) -> HeldPress? {
        switch owner {
        case .dragKey(let press, _):
            return heldDragPress == press ? liveHeldPressLocked(press.control.key) : nil
        case .buttonKey(let press, let mayBeUp):
            let state = heldPressLedger.state(press)
            return state == .live || mayBeUp && state == .released ? press : nil
        }
    }

    // MARK: Checking the keys

    /// The next check comes after `periodicNanoseconds`, or earlier if the time for a release is over before that. The
    /// clock is read after the limits, as in `ownerCutoffHasPassedLocked`.
    func heldInputCheckDeadline(for session: SessionToken, periodicNanoseconds: UInt64) -> RuntimeDeadline? {
        lock.withLock {
            guard keyIsDown != nil, acceptedSession == session, !watchedKeysLocked().isEmpty else { return nil }
            let cutoff = heldOwnerKeysLocked().compactMap(currentHeldPressLocked)
                .compactMap(heldPressLedger.cutoff).min()
            let now = monotonicNowNanoseconds()
            let due = min(now.later(by: periodicNanoseconds), max(now, cutoff ?? .max))
            return RuntimeDeadline(dueNanoseconds: due) { [self] in monotonicNowNanoseconds() }
        }
    }

    /// Reads every held key and settles the ones that are up.
    ///
    /// The reads run without the lock, so key events and a cancellation never wait for them. If a key event comes
    /// meanwhile, the keys are read again. After three such tries the result is deferred. A key that reads as up is
    /// noted at once, for exactly that press, whether or not the rest of the check counts.
    func confirmHeldInput(for session: SessionToken) -> HeldInputConfirmation {
        for _ in 0..<3 {
            guard let (keyIsDown, presses, sequence) = lock.withLock({
                () -> (@Sendable (String) -> Bool, [HeldPress], UInt64)? in
                guard let keyIsDown, acceptedSession == session else { return nil }
                return (keyIsDown, watchedKeysLocked().sorted().compactMap(currentHeldPressLocked), keyEventSequence)
            }) else { return .confirmed }
            for press in presses where !keyIsDown(press.key) {
                heldPressLedger.suspend(press, at: monotonicNowNanoseconds())
            }
            let result: HeldInputConfirmation? = lock.withLock {
                guard acceptedSession == session else { return .confirmed }
                guard keyEventSequence == sequence else { return nil }
                return settleUnconfirmedHeldInputLocked()
            }
            if let result { return result }
        }
        return .deferred
    }

    /// Settles every key that was read as up, by this check or by the last check of a step.
    ///
    /// A movement, scroll or speed key is released at once. A key that holds a button gets its time first, because its
    /// key-up may still come. After that time the session ends, whatever the key reads by then.
    ///
    /// Arpino still keeps a settled key from the front app until its late key-up. Its next press counts as new.
    private func settleUnconfirmedHeldInputLocked() -> HeldInputConfirmation {
        let ownerKeys = heldOwnerKeysLocked()
        let suspended = watchedKeysLocked().sorted().compactMap { key -> (key: String, cutoff: UInt64)? in
            currentHeldPressLocked(key).flatMap(heldPressLedger.cutoff).map { (key, $0) }
        }
        let now = monotonicNowNanoseconds()
        let releaseWasHidden = suspended.contains { ownerKeys.contains($0.key) && now >= $0.cutoff }
        for (key, _) in suspended where !ownerKeys.contains(key) || releaseWasHidden {
            heldDirectionKeys.removeValue(forKey: key)
            heldScrollKeys.removeValue(forKey: key)
            heldSpeedKeys.removeValue(forKey: key)
            keyOrigins[key] = .settled
        }
        if releaseWasHidden {
            forceFailOpenLocked()
            return .endsSession
        }
        // If one of two opposing scroll keys is up, the other one now has a direction. Next to a held button that is a
        // clash.
        if let session = acceptedSession, let clash = pointerButtonMeetsScrollLocked() {
            failOpenForKeyClashLocked(clash, session: session)
            return .endsSession
        }
        return .confirmed
    }

    // MARK: Keys that close Free Mode

    /// Ends the session as any other failure does, and notes why, so that the overlay can say it.
    func failOpenForKeyClashLocked(_ clash: FreeModeKeyClash, session: SessionToken) {
        forceFailOpenLocked()
        freeModeKeyClash = (session, clash)
    }

    func failOpenForKeyClashWhileReleaseOwed(_ session: SessionToken) -> FreeModeKeyClash? {
        lock.withLock {
            guard acceptedSession == session,
                  let clash = pointerButtonMeetsScrollLocked(releaseOwedBy: session) else { return nil }
            failOpenForKeyClashLocked(clash, session: session)
            return clash
        }
    }

    func takeFreeModeKeyClash(for session: SessionToken) -> FreeModeKeyClash? {
        lock.withLock {
            guard let record = freeModeKeyClash, record.session == session else { return nil }
            freeModeKeyClash = nil
            return record.clash
        }
    }
}
