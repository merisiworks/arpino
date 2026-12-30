import Foundation

// Every button that the kernel pressed must come up again, also when something fails.
//
// Whoever ends a session decides, under the same lock, whether its button must go up. The cleanup releases it only for
// its owner. So a cleanup that runs late never touches a button that a later session has pressed.
//
// macOS can refuse a release, or not confirm it. The cleanup tries three times and then stops, so a release is never
// repeated forever. The button stays recorded, and nothing else can begin. But no try is the last one: three more come
// with Escape, with a key that opens a mode, with Pause, Resume or Quit, when the permission comes back, and when the
// person is back after a sleep or a lock, or a display has changed.
//
// All cleanup runs on one queue. It never waits for the output queue, where a step can hang. What must know how the
// cleanup has ended comes behind it on the same queue.
extension SafetyKernel {
    // MARK: What is still owed

    var pointerReleaseDebtIsSettled: Bool { lock.withLock { pointerReleaseDebtIsSettledLocked } }

    var pointerReleaseDebtIsSettledLocked: Bool { pressedButton == nil && !pressIsOnItsWay }

    /// Every button is up, and no step is on its way to macOS.
    var isAtRestLocked: Bool { pressedButton == nil && !stepIsOnItsWay }

    func setPointerReleaseConfirmationObserver(_ observer: (@Sendable () -> Void)?) {
        lock.withLock { pointerReleaseConfirmationObserver = observer }
    }

    func pointerReleaseDebtMaySettleLocked() {
        guard pointerReleaseDebtIsSettledLocked, let observer = pointerReleaseConfirmationObserver else { return }
        pointerAcknowledgementQueue.async { observer() }
    }

    // MARK: Before the app quits

    /// Ends everything, releases the button, and then says whether the kernel is at rest.
    ///
    /// The output queue can be in the middle of a step, and only that queue can end it. The end of a step also releases
    /// its button. So if the kernel is not at rest after the first look, this waits for the work that the output queue
    /// has now, and looks once more. If macOS never ends that step, there is no answer. The caller must not wait
    /// forever.
    func prepareForShutdown(completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void) {
        lock.withLock {
            forceFailOpenLocked()
            releaseButtonLocked(again: true)
            started = false
            shuttingDown = true
        }
        pointerCleanupQueue.async { [self] in
            if lock.withLock({ isAtRestLocked }) { return completion(.safeToTerminate) }
            pointerOutputQueue.async { [self] in
                pointerCleanupQueue.async { [self] in
                    completion(lock.withLock { isAtRestLocked } ? .safeToTerminate : .unsafeToTerminate)
                }
            }
        }
    }

    // MARK: Releasing

    func retryRelease() { lock.withLock { releaseButtonLocked(again: true) } }

    /// Begins to release the button that is down, unless its click or its drag is in order. Every end of a session and
    /// of a step comes here.
    ///
    /// - Parameter again: Something new has happened, so there are three more tries.
    func releaseButtonLocked(again: Bool = false) {
        if again { pressedButton?.triesLeft = PressedButton.tries }
        guard let button = pressedButton, !button.isInCleanup, button.triesLeft > 0,
              !isInOrderLocked(button.owner) else { return }
        pressedButton?.isInCleanup = true
        // This keeps the kernel alive until the button is up, even if nothing else does.
        pointerCleanupQueue.async { [self] in
            while lock.withLock({ pressedButton?.owner == button.owner }) {
                guard tryAgainAfterRelease(of: button) else { return }
            }
        }
    }

    /// Whether this click or this drag still goes on. Then it releases its button itself.
    private func isInOrderLocked(_ owner: PressedButton.Owner) -> Bool {
        switch owner {
        case .effect(let request): armedPointerEffect == request
        case .drag(let drag): dragLifecycle?.owner == drag && dragLifecycle?.phase != .over
        }
    }

    /// Releases the button once. True if the cleanup must try again.
    private func tryAgainAfterRelease(of button: PressedButton) -> Bool {
        let result = switch button.owner {
        case .effect(let request): pointerEffectOutput.releaseForRecovery(button.button, expectedOwner: request)
        case .drag(let drag): pointerEffectOutput.releaseDragForRecovery(owner: drag)
        }
        return lock.withLock {
            guard var now = pressedButton, now.owner == button.owner else { return false }
            if result == .posted {
                pressedButton = nil
                return false
            }
            // The planned release can be on its way, and then the output takes no other one. If it fails, the end of
            // its step begins a new cleanup.
            let plannedReleaseMayFollow = result == .failedBeforePosting && stepIsOnItsWay
            if !plannedReleaseMayFollow { now.triesLeft -= 1 }
            now.isInCleanup = !plannedReleaseMayFollow && now.triesLeft > 0
            pressedButton = now
            return now.isInCleanup
        }
    }
}
