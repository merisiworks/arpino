import Dispatch
@testable import ArpinoCore

/// What tests ask of the real kernel: to wait for its queues, to hold one of them, and to run code at a chosen moment.
extension SafetyKernel {
    /// Whether no button that the kernel pressed is still down.
    var pointerButtonCleanupLedgerIsEmpty: Bool { lock.withLock { pressedButton == nil } }

    /// Every key that the kernel still knows something about.
    var rememberedKeys: Set<String> {
        lock.withLock {
            var ledger = ""
            dump(heldPressLedger, to: &ledger)
            let inTheLedger = ledger.matches(of: /key: "(\w+)"/).map { String($0.1) }
            return Set(keyRoutes.keys).union(keyOrigins.keys).union(heldPressRevisions.keys)
                .union(heldChoosingKeys).union(heldNudgeKeys).union(inTheLedger)
                .union(heldDirectionKeys.keys).union(heldScrollKeys.keys).union(heldSpeedKeys.keys)
                .union(heldButtonKeys.keys).union([heldClickKey?.key, heldDragPress?.control.key].compactMap(\.self))
        }
    }

    // MARK: Waiting

    /// Waits for all cleanup that is queued now.
    func drainPointerCleanupForTests() { pointerCleanupQueue.sync {} }

    /// Waits for all effects and drag steps that are queued now, then for the cleanup and the answers that they caused.
    func drainPointerOutputForTests() {
        pointerOutputQueue.sync {}
        pointerCleanupQueue.sync {}
        pointerAcknowledgementQueue.sync {}
    }

    /// The same for a kernel whose effects can wait for an answer of the test. False if one of them does so now.
    func drainPointerOutput(at desk: AnswerDesk) -> Bool {
        guard desk.drain(pointerOutputQueue) else { return false }
        pointerCleanupQueue.sync {}
        pointerAcknowledgementQueue.sync {}
        return true
    }

    /// Waits for all answers to the runtime that are queued now.
    func drainPointerAcknowledgementsForTests() { pointerAcknowledgementQueue.sync {} }

    /// Holds every later answer to the runtime until the test calls the returned function. In between, the kernel has
    /// already recorded what the runtime does not know yet.
    func holdPointerAcknowledgementsForTests() -> @Sendable () -> Void {
        let held = DispatchSemaphore(value: 0)
        pointerAcknowledgementQueue.async { held.wait() }
        return { held.signal() }
    }

    /// Holds all cleanup that the kernel queues from now on, and the answers that wait for it, until the test calls the
    /// returned function.
    func holdPointerCleanupForTests() -> @Sendable () -> Void {
        let held = DispatchSemaphore(value: 0)
        pointerCleanupQueue.async { held.wait() }
        return { held.signal() }
    }

    // MARK: Running code at a chosen moment. See `TestHooks` for the moment.

    func onPlannedPrimitiveResultForTests(
        _ hook: (@Sendable (PointerEffectPrimitive, PointerPrimitiveOutputResult) -> Void)?
    ) {
        lock.withLock { testHooks.plannedStepResult = hook }
    }
}
