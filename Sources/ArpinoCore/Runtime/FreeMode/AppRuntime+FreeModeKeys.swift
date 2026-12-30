import Foundation

// The keys of Free Mode: what the press or the release of one changes.

/// A key of Free Mode went down or up.
struct FreeModeKeyChange {
    let key: FreeModeKey
    let isHeld: Bool
    /// The press that begins or ends here. Nil if a check of the held keys found the key up.
    var press: HeldPress?
    /// The click or the drag of a button key has them.
    var modifiers: Set<KeyModifier> = []
    /// The kernel's number for the event. The lines of a scroll key carry it.
    var routedAt: UInt64?
    /// Where a key that clicks acts.
    var place = KeyPlace()
}

extension AppRuntime {
    // MARK: A key

    func changeFreeModeKeyLocked(_ key: FreeModeKeyChange, _ session: OpenSession) -> FollowUp {
        var followUp = changeKeyLocked(key, session) ?? .wait
        followUp.work.append { [self] in
            startNextStep()
            if key.isHeld { armHeldKeyCheck(for: session.token) }
        }
        return followUp
    }

    private func changeKeyLocked(_ change: FreeModeKeyChange, _ session: OpenSession) -> FollowUp? {
        guard let freeMode = session.freeMode else { return nil }
        let motion = freeMode.motion
        // A click closes Free Mode, so its keys mean nothing any more. While the drag key picks up its item or sends
        // it somewhere, they do not count yet: the end of that takes them all at once.
        guard motion?.clickWaits != true, session.keyDrag.map({ $0.phase == .holding }) != false else { return nil }
        // The key can be up again already. Its lines count all the same. Nothing scrolls during a drag, but if the
        // kernel lets a scroll key through while the button comes up, its lines follow.
        if case .scroll(let direction) = change.key, change.isHeld,
           session.drag?.step?.request.operation.isRelease ?? (session.drag == nil) {
            motion?.owedLines.append(.init(direction: direction, routedAt: change.routedAt))
        }
        guard isCurrentLocked(change, in: session) else { return nil }
        // That key presses the primary button, like the key of that button, so only the press tells the two apart.
        if let press = change.press, press.key == session.environment.settings.clickAndExitKey {
            return changeClickAndExitKeyLocked(press, change, session, freeMode)
        }
        let before = freeMode.keys
        freeMode.keys.change(change.key, isHeld: change.isHeld)
        guard freeMode.keys != before else { return nil }
        if let motion {
            followKeysLocked(change, freeMode.keys, before: before, session, motion)
            if case .button(let button) = change.key, change.isHeld,
               !buttonPressedLocked(button, change, session, motion) { return cancelSessionLocked() }
        }
        return showKeysLocked(session, freeMode)
    }

    /// Return, or the key that is set instead of it, clicks when it comes up, and then Free Mode closes. Movement keys
    /// can still be down, and the pointer goes on until the click. So nobody has to let go of one key before the other.
    private func changeClickAndExitKeyLocked(
        _ press: HeldPress, _ change: FreeModeKeyChange, _ session: OpenSession, _ freeMode: RuntimeFreeMode
    ) -> FollowUp? {
        guard let motion = freeMode.motion else { return nil }
        if change.isHeld {
            motion.clickAndExit = .init(
                press: press, modifiers: change.modifiers, chosen: freeMode.takeChosen())
            motion.owedLines.removeAll()
        } else {
            // A release counts only if its press did.
            guard press == motion.clickAndExit?.press else { return nil }
            motion.clickAndExit?.isReleased = true
            motion.clickAndExit?.place =
                goalIsReachedLocked(session, motion, at: change.place) ? change.place.point : nil
        }
        return showKeysLocked(session, freeMode)
    }

    /// The keyboard and the checks of the held keys report the same keys, and one of them can be late. So a press
    /// counts only while it lasts, and a release only if no newer press holds the key. Every press and release of a
    /// button key counts, because each tap is a click. The kernel checks the press again before the button goes down.
    private func isCurrentLocked(_ change: FreeModeKeyChange, in session: OpenSession) -> Bool {
        if case .button = change.key { return true }
        if change.isHeld {
            return change.press.map { safetyKernel.isHeldPressCurrent($0, session: session.token) } == true
        }
        let held = safetyKernel.heldContributions(for: session.token) ?? HeldContributions()
        return switch change.key {
        case .direction(let direction): !held.directions.contains(direction)
        case .scroll(let direction): !held.scrollDirections.contains(direction)
        case .speed(let speed): !held.speeds.contains(speed)
        case .button: true
        }
    }

    // MARK: What follows from it

    private func followKeysLocked(
        _ change: FreeModeKeyChange, _ keys: FreeModeHeldKeys, before: FreeModeHeldKeys, _ session: OpenSession,
        _ motion: RuntimeFreeModeMotion
    ) {
        if keys.direction != before.direction {
            motion.steps.resetMove()
        } else if keys.speedClass != before.speedClass {
            motion.steps.speedChanged()
        }
        if keys.scrollDirection != before.scrollDirection { motion.steps.resetScroll() }
        if case .button = change.key, !change.isHeld {
            session.drag?.releaseRequested = true
            session.freeMode?.origin = nil
        }
    }

    /// The overlay shows the keys that are held now.
    private func showKeysLocked(_ session: OpenSession, _ freeMode: RuntimeFreeMode) -> FollowUp {
        let now = nowNanoseconds()
        freeMode.limit.renew(at: now)
        if let motion = freeMode.motion {
            motion.keysChanged()
            // What is on its way belongs to the frame on screen, so the next one must wait. The lines of a scroll key
            // go out on that frame, too.
            let linesComeNow = !motion.owedLines.isEmpty && frameIsVisibleLocked
            if linesComeNow || session.pendingEffect != nil || session.drag?.step != nil {
                motion.needsFrame = true
                return .wait
            }
            // The same for the click or the drop that comes now.
            if motion.clickWaits || session.drag?.releaseRequested == true { return .wait }
            motion.steps.pause(at: now)
        }
        return nextFrameLocked(session)
    }

    /// The button goes down at once, because the person may want to drag. If the pointer does not move until the
    /// release, it was a click. False if the kernel closes Free Mode instead.
    private func buttonPressedLocked(
        _ button: PointerButton, _ change: FreeModeKeyChange, _ session: OpenSession, _ motion: RuntimeFreeModeMotion
    ) -> Bool {
        guard session.drag == nil, let press = change.press,
              safetyKernel.beginButtonDrag(press, for: session.token) else { return false }
        session.drag = ButtonDrag(
            button, press: press, modifiers: change.modifiers, place: change.place.point,
            chosen: session.freeMode?.takeChosen())
        session.freeMode?.origin = change.place.point.flatMap(session.geometry.gridPoint)
        // Nothing may scroll away what the button presses.
        motion.owedLines.removeAll()
        return true
    }

    // MARK: The kernel's keys

    /// During the pickup of an item, only the kernel followed the keys. Now exactly those count that it knows as held.
    func matchFreeModeToHeldKeysLocked(_ session: OpenSession) {
        session.freeMode?.keys.hold(exactly: safetyKernel.heldContributions(for: session.token) ?? HeldContributions())
    }

    /// When a button goes down, the kernel lets go of the scroll keys that were held before. None of them may scroll
    /// after the drag, and the next press of each must scroll its lines at once.
    func dropScrollKeysThatTheKernelDroppedLocked(_ session: OpenSession) {
        guard let freeMode = session.freeMode, let held = safetyKernel.heldContributions(for: session.token)
        else { return }
        for direction in freeMode.keys.heldScrollDirections.subtracting(held.scrollDirections) {
            freeMode.keys.change(.scroll(direction), isHeld: false)
        }
    }
}
