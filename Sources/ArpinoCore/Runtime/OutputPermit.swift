import Foundation

/// A click, a move or a scroll on its way to macOS.
struct PendingEffect: Sendable {
    let request: PointerEffectRequest
    let permit: OutputPermit
    /// The held keys that a step of Free Mode depends on.
    let heldInput: RuntimeHeldInputAuthorization?
}

/// Whom to ask about the place where an output acts. It is empty for a place on a display, which belongs to nobody.
struct OutputTarget: Sendable {
    /// The window of the mode.
    var window: (any RuntimeWindow)?
    /// The control that a click must reach there. Without one, the click must reach the window.
    var control: TargetChecks?

    var isEmpty: Bool { window == nil && control == nil }
}

/// Says whether an output may still reach macOS.
///
/// Some time passes between the key that asks for an output and the moment when it is posted. In between, the overlay
/// can change, a window can move or a control can go away. So the permit knows everything that must still be true, and
/// the kernel asks it right before each event, on the pointer's queue. Only the rest of a click, after its first press,
/// no longer depends on it. The permit has its own lock and asks only what has its own too. So that queue never waits
/// for the runtime.
final class OutputPermit: @unchecked Sendable {
    /// What was no longer as the person saw it.
    enum Refusal {
        /// The overlay shows something else, or the time of Free Mode is over.
        case overlay
        case window, control
        /// The app did not say in time whether the control is there.
        case noAnswer
    }

    /// The overlay that the output belongs to.
    private let frame: UInt64
    private let frames: OverlayFrameCounter
    let target: OutputTarget
    private let limit: FreeModeTimeLimit?
    private let nowNanoseconds: @Sendable () -> UInt64

    private let lock = NSLock()
    private var firstRefusal: Refusal?
    private var madeMove: Move?

    init(
        frame: UInt64, of frames: OverlayFrameCounter, on target: OutputTarget, limit: FreeModeTimeLimit?,
        nowNanoseconds: @escaping @Sendable () -> UInt64
    ) {
        self.frame = frame
        self.frames = frames
        self.target = target
        self.limit = limit
        self.nowNanoseconds = nowNanoseconds
    }

    /// The questions of this permit in the form in which the kernel asks them, together with the held keys.
    func checks(_ heldInput: RuntimeHeldInputAuthorization?) -> RuntimeSubmissionChecks {
        RuntimeSubmissionChecks(
            heldInput: heldInput, probe: { [self] in look(at: $0, withButton: $1) },
            isCurrent: { [self] in isCurrent() },
            moveIsMade: { [self] start in lock.withLock { madeMove = Move(start: start) } })
    }

    /// A move that macOS has.
    struct Move {
        /// Where the pointer was before. Nil if macOS did not say.
        let start: DesktopPoint?
    }

    /// The move of this output, as soon as macOS has it. The runtime hears of its end only later.
    var move: Move? { lock.withLock { madeMove } }

    /// Nil if the permit has never refused.
    var refusal: Refusal? { lock.withLock { firstRefusal } }

    /// The page may have moved. From now on, the place of a control can belong to another one that looks the same to
    /// the app.
    func controlMayHaveMoved() { if target.control != nil { _ = refuse(.control) } }

    /// Asks macOS and the app about the place of the event. That can take a while.
    ///
    /// A click and each step of a drag must reach the window or the control. A mere move does nothing at its place, so
    /// for that it is enough that the control is still the same one.
    private func look(at place: DesktopPoint, withButton: Bool) -> Bool {
        // The answer about a control says more than one about the window. The control can also lie in a list that is a
        // window of its own.
        if let control = target.control {
            return switch control.look(withButton ? .beforeThePress : .beforeTheMove, place) {
            case .isThere: true
            case .hasChanged: refuse(.control)
            case .unknown: refuse(.noAnswer)
            }
        }
        guard withButton, let window = target.window else { return true }
        return window.isOnTop(at: place) || refuse(.window)
    }

    /// Whether everything still holds. This waits for nothing.
    private func isCurrent() -> Bool {
        guard refusal == nil else { return false }
        guard frames.isCurrent(frame), limit?.remaining(at: nowNanoseconds()) != 0 else { return refuse(.overlay) }
        if target.window?.isCurrent == false { return refuse(.window) }
        return target.control?.isCurrent() != false || refuse(.control)
    }

    private func refuse(_ refusal: Refusal) -> Bool {
        lock.withLock { firstRefusal = firstRefusal ?? refusal }
        return false
    }
}
