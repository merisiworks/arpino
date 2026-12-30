import Foundation

// Whether a prepared step still fits the keys that were pressed since. `RoutedInput.swift` has the types and the rules.
//
// The held keys note their own changes, see the state in `SafetyKernel.swift`.
extension SafetyKernel {
    // MARK: A button and scrolling at once

    /// Free Mode cannot press a button and scroll at once. This says whether a held key asks for both, and which keys
    /// clash.
    ///
    /// Two scroll keys that cancel each other do not scroll, so they clash with nothing. Once a drag holds its item,
    /// scroll keys are ignored (`freeModeButtonDownIsConfirmedLocked`, `prepareKeyDrag`).
    ///
    /// The runtime gives a session if its drag cannot be released yet although the key of the drag is already up. No
    /// key is held then, so the drag itself says which keys clash.
    func pointerButtonMeetsScrollLocked(
        releaseOwedBy session: SessionToken? = nil
    ) -> FreeModeKeyClash? {
        guard effectiveScrollVector != nil else { return nil }
        if !heldButtonKeys.isEmpty { return .scrollAndClick }
        // The key of a drag can be up before the button is. It still counts until the button really comes up.
        if buttonKeyDrag?.isReleasing == false { return .scrollAndClick }
        if freeModeInputActive && heldDragPress != nil { return .scrollAndDrag }
        guard let session else { return nil }
        return keyDragSession == session ? .scrollAndDrag : .scrollAndClick
    }

    /// Whether a held mouse-button key now drags an item. Its button must be down, confirmed by macOS, and the key
    /// still held. From then on scroll keys do nothing. Before that, a scroll key ends the session.
    func freeModeButtonDownIsConfirmedLocked() -> Bool {
        guard freeModeInputActive, keyDragSession == nil, dragLifecycle?.phase == .held,
              let press = buttonKeyDrag?.press else { return false }
        return currentHeldPressLocked(press.key) == press
    }

    // MARK: The last decision about a step

    /// Whether no key speaks against this effect: the keys that it depends on are still held, and none came since that
    /// refuses it.
    func keysAdmitLocked(_ effect: PointerEffectRecord) -> Bool {
        // Any key that came after this release takes the move back.
        if case .continueGuidedSelection(let release) = effect.request.completionPolicy {
            return lastGuidedMoveRelease == release
        }
        return effect.checks.heldInput?.admits() != false
            && keysAdmitLocked(FreeModeStep(effect.request), since: effect.routedAt)
    }

    private func keysAdmitLocked(_ step: FreeModeStep?, since revision: UInt64) -> Bool {
        step.map { routedInput.routed($0.refusedBy, since: revision) } != true
    }

    /// The same for the down or a move of a drag.
    ///
    /// If the drag key was only tapped, no key is held for its drag. Then nothing is compared here, because every key
    /// that speaks against that drag has already ended the session.
    func keysAdmitLocked(_ step: KernelDragStep) -> Bool {
        guard let heldInput = step.checks.heldInput else { return true }
        // The item also goes to a place that was chosen in the grid or with an arrow key. Then no held key moves it.
        return heldInput.admits() && keysAdmitLocked(heldInput.motion.isEmpty ? nil : .motionStep, since: step.routedAt)
    }
}
