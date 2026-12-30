import Foundation

// What the kernel remembers about buttons, drags and effects.

/// The button that the kernel has pressed. There is never more than one, because nothing else begins before it is up.
struct PressedButton {
    /// Who pressed it. Only the owner's release, or the cleanup for exactly this owner, may let it go.
    enum Owner: Equatable {
        case effect(PointerEffectRequest)
        case drag(PointerDragOwner)
    }

    static let tries = 3

    let button: PointerButton
    let owner: Owner
    /// How often the cleanup may still try to release it. Only something new gives it more tries.
    var triesLeft = tries
    /// The cleanup is at work on it, or will be in a moment.
    var isInCleanup = false
}

/// The drag that has its button down, or puts it down now.
struct KernelDragLifecycle {
    enum Phase {
        /// The last checks of the down can still refuse it.
        case starting
        /// The button goes down now.
        case pressing
        case held
        /// The drag is over, but one of its steps is still running. No mode can open before that step has ended.
        case over
    }

    let owner: PointerDragOwner
    var phase: Phase
    /// Arpino has begun to move the pointer with the button down.
    var hasMoved = false
}

/// One step of a drag, on its way to macOS.
struct KernelDragStep: Sendable {
    let request: PointerDragRequest
    let owner: PointerDragOwner
    /// Where the step begins, as `PointerEffectOutput.postDrag` takes it.
    let start: DesktopPoint?
    let checks: RuntimeSubmissionChecks
    let completion: @Sendable (PointerDragAcknowledgement) -> Void
    /// The number of the latest input when its keys were named.
    let routedAt: UInt64
}

/// A click or a drag with a mouse-button key, from the runtime's decision to start it until the runtime has seen its
/// end. It exists before the button is down, while the first frame is still drawn.
struct ButtonKeyDrag {
    /// The press that began it.
    let press: HeldPress
    /// The release of the button has begun, so the page may scroll again.
    var isReleasing = false
}

/// One click, move or scroll, from its request to its answer.
struct PointerEffectRecord {
    let request: PointerEffectRequest
    let checks: RuntimeSubmissionChecks
    let completion: @Sendable (PointerEffectAcknowledgement) -> Void
    /// The number of the key that asked for it, or of the latest input when its keys were named or when the kernel took
    /// it. A later key can refuse it.
    let routedAt: UInt64
    /// Set when it has ended. The answer can still wait for the cleanup of a button.
    var outcome: PointerEffectOutcome?
    /// So many downs of this effect has macOS got. A later release does not change that.
    var presses = 0
    var hasPressed: Bool { presses > 0 }
    /// Nobody can say that the pointer is where this effect had sent it.
    var moveHasFailed = false
    /// The runtime's own check has said no before the first down. Then the runtime also decides what happens next.
    var runtimeHasRefused = false
}

// MARK: - Rules for one call

/// The last check of one step, which the output runs in two parts: first the live reads, which can block, then the
/// quick checks. Each part runs once and in this order. Every other call is refused.
final class PointerPrimitiveSubmissionAdmission: @unchecked Sendable {
    private let lock = NSLock()
    private var probeStarted = false
    private var probePassed = false
    private var checked = false
    private var denied = false

    var wasDenied: Bool { lock.withLock { denied } }

    func probe(_ predicate: () -> Bool) -> Bool {
        guard lock.withLock({
            guard !probeStarted, !checked else { denied = true; return false }
            probeStarted = true
            return true
        }) else { return false }
        let passed = predicate()
        lock.withLock { if passed { probePassed = true } else { denied = true } }
        return passed
    }

    func check(_ predicate: () -> Bool) -> Bool {
        guard lock.withLock({
            guard probePassed, !checked else { denied = true; return false }
            checked = true
            return true
        }) else { return false }
        let permitted = predicate()
        if !permitted { lock.withLock { denied = true } }
        return permitted
    }
}
