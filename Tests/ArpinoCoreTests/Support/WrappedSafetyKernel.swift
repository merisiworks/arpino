@testable import ArpinoCore

/// A test's kernel around the real one, which answers every call that the test does not write itself.
protocol WrappedSafetyKernel: SafetyKernelControlling {
    var kernel: SafetyKernel { get }
}

extension WrappedSafetyKernel {
    func start() { kernel.start() }
    func prepareForShutdown(completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void) {
        kernel.prepareForShutdown(completion: completion)
    }
    func setKeyMap(_ map: KeyMap?) { kernel.setKeyMap(map) }
    func setPassesEveryKey(_ passes: Bool) { kernel.setPassesEveryKey(passes) }
    func inputStreamDisconnected() { kernel.inputStreamDisconnected() }

    func forceFailOpen() { kernel.forceFailOpen() }
    func retryRelease() { kernel.retryRelease() }

    func renewRuntimeHeartbeat() -> Bool { kernel.renewRuntimeHeartbeat() }
    func runtimeHeartbeatWatchdogTick() -> RuntimeHeartbeatWatchdogTickResult { kernel.runtimeHeartbeatWatchdogTick() }
    func recoverRuntimeHeartbeatAfterExplicitRestart() -> Bool { kernel.recoverRuntimeHeartbeatAfterExplicitRestart() }
    func claimRuntimeHeartbeatWatchdogTrip() -> Bool { kernel.claimRuntimeHeartbeatWatchdogTrip() }

    func observeInput(_ event: KeyEvent) -> KeyDecision { kernel.observeInput(event) }
    func route(_ event: KeyEvent) -> KeyRouting { kernel.route(event) }
    func observeWaitingInput(_ event: KeyEvent) -> KeyDecision { kernel.observeWaitingInput(event) }
    func forget(_ events: [KeyEvent]) { kernel.forget(events) }
    func letPass(_ event: KeyEvent) -> KeyDecision { kernel.letPass(event) }
    func clickEnds(_ session: SessionToken) -> Bool { kernel.clickEnds(session) }
    func holdsMouseButton(_ key: String) -> Bool { kernel.holdsMouseButton(key) }

    func typingIsProtected() -> Bool { kernel.typingIsProtected() }

    func openSession(_ mode: SessionMode, _ scope: OverlayScope, _ lease: PointerEffectLease) -> SessionToken? {
        kernel.openSession(mode, scope, lease)
    }
    func setQuickSearchActive(_ active: Bool, for session: SessionToken) {
        kernel.setQuickSearchActive(active, for: session)
    }
    func setLettersNudge(_ nudge: Bool) -> Bool { kernel.setLettersNudge(nudge) }

    func armPointerEffect(_ request: PointerEffectRequest) -> Bool { kernel.armPointerEffect(request) }
    func performPointerEffect(
        _ request: PointerEffectRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) {
        kernel.performPointerEffect(request, checks: checks, completion: completion)
    }
    func failOpen(unlessPressedBy request: UInt64?) -> Bool {
        kernel.failOpen(unlessPressedBy: request)
    }

    func beginButtonDrag(_ press: HeldPress, for session: SessionToken) -> Bool {
        kernel.beginButtonDrag(press, for: session)
    }
    func endButtonDrag(for session: SessionToken) { kernel.endButtonDrag(for: session) }
    func performDrag(
        _ request: PointerDragRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerDragAcknowledgement) -> Void
    ) {
        kernel.performDrag(request, checks: checks, completion: completion)
    }
    func setMouseTakeoverObserver(_ observer: (@Sendable (PointerDragOwner) -> Void)?) {
        kernel.setMouseTakeoverObserver(observer)
    }
    func prepareKeyDrag(_ press: DragKeyPress) -> Bool { kernel.prepareKeyDrag(press) }
    func setKeyDragSteering(free: Bool, session: SessionToken) -> Bool {
        kernel.setKeyDragSteering(free: free, session: session)
    }

    var pointerReleaseDebtIsSettled: Bool { kernel.pointerReleaseDebtIsSettled }
    func setPointerReleaseConfirmationObserver(_ observer: (@Sendable () -> Void)?) {
        kernel.setPointerReleaseConfirmationObserver(observer)
    }

    func confirmHeldInput(for session: SessionToken) -> HeldInputConfirmation {
        kernel.confirmHeldInput(for: session)
    }
    func isHeldPressCurrent(_ press: HeldPress, session: SessionToken) -> Bool {
        kernel.isHeldPressCurrent(press, session: session)
    }
    func heldContributions(for session: SessionToken) -> HeldContributions? {
        kernel.heldContributions(for: session)
    }
    func heldInputAuthorization(
        for session: SessionToken, owner: HeldOwnerQuery?, motion: HeldContributions
    ) -> HeldInputAuthorizationDecision {
        kernel.heldInputAuthorization(for: session, owner: owner, motion: motion)
    }
    func heldInputCheckDeadline(for session: SessionToken, periodicNanoseconds: UInt64) -> RuntimeDeadline? {
        kernel.heldInputCheckDeadline(for: session, periodicNanoseconds: periodicNanoseconds)
    }

    func takeFreeModeKeyClash(for session: SessionToken) -> FreeModeKeyClash? {
        kernel.takeFreeModeKeyClash(for: session)
    }
    func failOpenForKeyClashWhileReleaseOwed(_ session: SessionToken) -> FreeModeKeyClash? {
        kernel.failOpenForKeyClashWhileReleaseOwed(session)
    }
}
