import Foundation

/// The side-specific modifiers admitted for modifier-only opening. These
/// are typed gesture sources, never physical key names for InputChord.
/// Each platform has two. Windows and Linux share the PC pair.
/// `allCases` lists all four, so anything shown to
/// a person must use `available(on:)` instead.
public enum ActivationGestureModifier: String, CaseIterable, Hashable, Sendable {
    case rightCommand
    case rightOption
    case rightControl
    case rightAlt

    public static func available(on platform: PlatformProfile) -> [ActivationGestureModifier] {
        switch platform {
        case .macOS: return [.rightCommand, .rightOption]
        case .windows, .linux: return [.rightControl, .rightAlt]
        }
    }

    /// Original keyboard profile. For admission use `available(on:)` since
    /// a physical key can belong to more than one platform.
    public var platform: PlatformProfile {
        switch self {
        case .rightCommand, .rightOption: return .macOS
        case .rightControl, .rightAlt: return .windows
        }
    }

    /// The key's name in a sentence; Mac labels keep their symbol suffix.
    fileprivate var keyName: String {
        switch self {
        case .rightCommand: return "Right Command"
        case .rightOption: return "Right Option"
        case .rightControl: return "Right Ctrl"
        case .rightAlt: return "Right Alt"
        }
    }

    fileprivate var labelName: String {
        switch self {
        case .rightCommand: return "Right Command (⌘)"
        case .rightOption: return "Right Option (⌥)"
        case .rightControl: return "Right Ctrl"
        case .rightAlt: return "Right Alt"
        }
    }
}

/// No Hold: a tap is exactly one bounded down/up of the modifier alone.
public enum ActivationGestureTap: String, CaseIterable, Hashable, Sendable {
    case singleTap
    case doubleTap
}

public struct ModifierActivationGesture: Hashable, Sendable {
    public let modifier: ActivationGestureModifier
    public let tap: ActivationGestureTap

    public init(modifier: ActivationGestureModifier, tap: ActivationGestureTap) {
        self.modifier = modifier
        self.tap = tap
    }

    /// Used only when the user explicitly switches a mode to gesture style.
    public static let `default` = ModifierActivationGesture(modifier: .rightCommand, tap: .doubleTap)

    /// An instruction, for sentences that tell someone what to do.
    public var instruction: String {
        "Tap \(modifier.keyName)" + (tap == .doubleTap ? " twice" : "")
    }

    public var label: String {
        (tap == .doubleTap ? "Double-tap " : "Single-tap ") + modifier.labelName
    }
}

/// A66. When and where a recognized modifier gesture ended, carried from the
/// tap to acceptance. The safety kernel alone decides whether it is still
/// current: a session minted for it expires at the release plus the
/// activation budget, on the kernel's own clock, however long admission,
/// the protected-input reads or window acquisition take, and acceptance
/// rechecks the display. Event timestamps are never compared with it (F47).
public struct ModifierGestureRelease: Sendable {
    /// The kernel's clock (`AppRuntime.activationClockNanoseconds`) when the
    /// release was seen.
    public let observedAtNanoseconds: UInt64
    /// Whether the pointer is still on the display it was on at the release
    /// (A60, A74). A tap accepted after its release always carries it (A99):
    /// the listener does not deliver such a tap with its display unknown.
    /// Nil only for a tap whose read passed before its release, delivered at
    /// once, when its release display is unknown.
    public let pointerIsOnReleaseDisplay: (@Sendable () -> Bool)?
    /// A80. The release's place in its listener's input order. The gesture
    /// stands only while no later input has reached that listener. Nil only
    /// where no listener delivers the gesture (tests of the kernel alone).
    public let input: GestureInputMark?

    public init(observedAtNanoseconds: UInt64,
                pointerIsOnReleaseDisplay: (@Sendable () -> Bool)? = nil,
                input: GestureInputMark? = nil) {
        self.observedAtNanoseconds = observedAtNanoseconds
        self.pointerIsOnReleaseDisplay = pointerIsOnReleaseDisplay
        self.input = input
    }
}

/// A80. The order in which input reached one keyboard listener. The listener
/// numbers each event it sees here first, before any other work or lock wait,
/// so an event still on its way to the runtime has already counted. A stream
/// restart counts too. Reading the latest number takes only this object's own
/// lock, which is never held while another is taken, so a callback waiting
/// on any other lock has already made itself visible to a decision.
public final class GestureInputSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var number: UInt64 = 0

    public init() {}

    /// Counts one input and returns its number.
    @discardableResult
    public func publish() -> UInt64 {
        lock.withLock {
            number &+= 1
            return number
        }
    }

    /// The number of the latest input counted.
    public var latest: UInt64 { lock.withLock { number } }
}

/// A80. One input's number in its listener's sequence.
public struct GestureInputMark: Sendable {
    public let sequence: GestureInputSequence
    public let number: UInt64

    public init(sequence: GestureInputSequence, number: UInt64) {
        self.sequence = sequence
        self.number = number
    }

    /// No input has reached the listener since this one.
    public var isLatest: Bool { sequence.latest == number }
}

/// Which opening modes are bound to a modifier gesture instead of their chord.
public struct ActivationGestureBindings: Equatable, Sendable {
    public var display: ModifierActivationGesture?
    public var window: ModifierActivationGesture?
    public var quick: ModifierActivationGesture?
    public var dialog: ModifierActivationGesture?

    public init(display: ModifierActivationGesture? = nil, window: ModifierActivationGesture? = nil,
                quick: ModifierActivationGesture? = nil, dialog: ModifierActivationGesture? = nil) {
        self.display = display
        self.window = window
        self.quick = quick
        self.dialog = dialog
    }

    public static let none = ActivationGestureBindings()

    /// What a new Mac install opens with. A test pins this to the packaged file.
    public static let packagedDefault = ActivationGestureBindings(
        display: ModifierActivationGesture(modifier: .rightCommand, tap: .singleTap),
        quick: ModifierActivationGesture(modifier: .rightOption, tap: .singleTap)
    )

    /// What a new Windows install opens with. A test pins this to its packaged file.
    public static let packagedWindowsDefault = ActivationGestureBindings(
        display: ModifierActivationGesture(modifier: .rightControl, tap: .singleTap),
        quick: ModifierActivationGesture(modifier: .rightAlt, tap: .singleTap)
    )

    public var all: [ModifierActivationGesture] { [display, window, quick, dialog].compactMap { $0 } }
    public var isEmpty: Bool { all.isEmpty }

    /// One modifier may own at most one gesture. A single tap and a double tap
    /// on the same modifier would make the first tap a prefix of the second.
    public var isConflictFree: Bool {
        Set(all.map(\.modifier)).count == all.count
    }

    public enum Mode: Equatable, Sendable { case display, window, quick, dialog }

    public func mode(for gesture: ModifierActivationGesture) -> Mode? {
        guard isConflictFree else { return nil }
        if display == gesture { return .display }
        if window == gesture { return .window }
        if quick == gesture { return .quick }
        if dialog == gesture { return .dialog }
        return nil
    }
}

/// One observation from the input stream as seen by the gesture recognizer.
/// Modifier events are reported only after they have been passed through
/// unchanged; the recognizer never decides routing.
public enum ModifierGestureObservation: Equatable, Sendable {
    /// A flags-changed edge of exactly one tracked side-specific modifier,
    /// decoded from its own device side bit consistently with the aggregate
    /// flag. `alone` is true when, after this edge, no other modifier or side
    /// is held apart from the edge's own modifier on a down edge. Sticky
    /// Caps Lock state is not a held modifier.
    case trackedEdge(ActivationGestureModifier, isDown: Bool, alone: Bool)
    /// A flags-changed edge of any other modifier, side or Caps Lock.
    /// `neutral` is true when no modifier at all is held after the edge.
    case otherModifier(neutral: Bool)
    /// Any keyboard key (mapped or unmapped), pointer button or scroll.
    /// `neutral` is true when the event reports no held modifier.
    case interference(neutral: Bool)
    /// Any Merisi-posted event. It cancels a partial sequence, but proves
    /// nothing about physical neutral state, held input or modifier sides.
    case ownFeedback
    /// Raw identity and phase survive normalization, including unmapped keys.
    case keyEdge(code: UInt16, isDown: Bool, modifiersNeutral: Bool)
    /// Public pressed-button bit range; values outside 0..<64 fail closed.
    case buttonEdge(button: UInt8, isDown: Bool, modifiersNeutral: Bool)
    /// Missing or contradictory side bits: history becomes unknown.
    case unknown
}

/// Finite, monotonic modifier-tap recognizer. It requires an observed
/// neutral baseline, emits at most one gesture per completed sequence and
/// cancels on anything it does not positively recognize.
public struct ModifierGestureRecognizer: Equatable, Sendable {
    public struct Timing: Equatable, Sendable {
        public let maximumHoldNanoseconds: UInt64
        public let maximumInterTapNanoseconds: UInt64
        public init(maximumHoldNanoseconds: UInt64 = 350_000_000,
                    maximumInterTapNanoseconds: UInt64 = 400_000_000) {
            self.maximumHoldNanoseconds = maximumHoldNanoseconds
            self.maximumInterTapNanoseconds = maximumInterTapNanoseconds
        }
    }

    public enum State: Equatable, Sendable {
        /// History unknown: wait for an observed neutral state.
        case needsNeutral
        case idle
        case down(ActivationGestureModifier, at: UInt64, completedTaps: Int)
        case awaitingSecondTap(ActivationGestureModifier, releasedAt: UInt64)
    }

    public private(set) var state: State = .needsNeutral
    public private(set) var bindings: ActivationGestureBindings
    public let timing: Timing
    private var lastTimestamp: UInt64?
    private var permitsInitialDown = true
    // Fixed 8 KiB bitset: never stores characters or an event history.
    private var heldKeys = [UInt64](repeating: 0, count: 1024)
    private var heldButtons: UInt64 = 0
    private var hasUnrepresentedHeldButton = false
    private var hasHeldInput: Bool {
        hasUnrepresentedHeldButton || heldButtons != 0 || heldKeys.contains { $0 != 0 }
    }

    public init(bindings: ActivationGestureBindings = .none, timing: Timing = Timing()) {
        self.bindings = bindings
        self.timing = timing
    }

    /// Restart, focus, configuration, lifecycle and permission changes all
    /// discard any partial sequence and require a fresh neutral baseline.
    public mutating func reset() {
        switch state {
        case .idle, .awaitingSecondTap: permitsInitialDown = true
        case .down: permitsInitialDown = false
        case .needsNeutral: break
        }
        state = .needsNeutral
        // Context reset cannot make an older release clear retained custody.
        // Only restart with a new stream baseline may reset its epoch.
    }

    /// A new stream baseline, never a substitute for a queued event's state.
    /// The native monitor suppresses recognition through its capture cutoff.
    public mutating func restart(heldKeyCodes: [UInt16], heldButtonMask: UInt64,
                                 modifiersNeutral: Bool) {
        heldKeys = [UInt64](repeating: 0, count: 1024)
        for code in heldKeyCodes { setKey(code, down: true) }
        heldButtons = heldButtonMask
        hasUnrepresentedHeldButton = false
        state = .needsNeutral
        permitsInitialDown = modifiersNeutral
        lastTimestamp = nil
    }

    /// A protected input gap (macOS secure input) may have hidden key and
    /// button edges, so history is broken. Any partial sequence ends. Each
    /// key believed held is checked against live state and kept only while
    /// it is still down; buttons take the live mask. A key still held keeps
    /// blocking taps until its release is seen; one released unseen no
    /// longer does. A later tracked press must still be alone to count.
    public mutating func reconcileAfterProtectedGap(keyIsHeld: (UInt16) -> Bool,
                                                    heldButtonMask: UInt64) {
        for index in heldKeys.indices where heldKeys[index] != 0 {
            var word = heldKeys[index]
            while word != 0 {
                let bit = word.trailingZeroBitCount
                word &= word - 1
                let code = UInt16(index * 64 + bit)
                if !keyIsHeld(code) { setKey(code, down: false) }
            }
        }
        heldButtons = heldButtonMask
        state = .needsNeutral
        permitsInitialDown = true
    }

    /// A full read of live input found keys or buttons held that no observed
    /// edge accounts for: pressed during a hidden interval. They block taps
    /// until their releases are seen, and any partial sequence ends.
    public mutating func noteUnseenHeldInput(keyCodes: [UInt16], buttonMask: UInt64) {
        for code in keyCodes { setKey(code, down: true) }
        heldButtons |= buttonMask
        poison()
    }

    /// A51. Whether an ordinary key is believed held. Only keys: Arpino's own
    /// clicks change the live button state, so no read can settle a button.
    public var believesHeldKeys: Bool { heldKeys.contains { $0 != 0 } }

    /// A51. Two full reads, with no edge between them and no protection,
    /// found no key held, so every key believed held was released out of
    /// view. Button custody stays. The tap in progress does not count: an
    /// observed release must come before a fresh gesture.
    public mutating func releaseKeysConfirmedUp() {
        heldKeys = [UInt64](repeating: 0, count: 1024)
        poison()
    }

    /// A50. Ends a partial gesture whose completed tap was not verified by
    /// its own read. Held-input custody is unchanged.
    public mutating func discardPartialGesture() {
        switch state {
        case .awaitingSecondTap: state = .idle
        case .down(_, _, let taps) where taps > 0: state = .idle
        default: break
        }
    }

    private mutating func poison() {
        state = .needsNeutral
        permitsInitialDown = false
    }

    private mutating func setKey(_ code: UInt16, down: Bool) {
        let index = Int(code) / 64
        let mask = UInt64(1) << (Int(code) % 64)
        if down { heldKeys[index] |= mask } else { heldKeys[index] &= ~mask }
    }

    public mutating func install(_ bindings: ActivationGestureBindings) {
        self.bindings = bindings.isConflictFree ? bindings : .none
        reset()
    }

    public mutating func observe(_ observation: ModifierGestureObservation,
                                 timestampNanoseconds now: UInt64) -> ModifierActivationGesture? {
        if let lastTimestamp, now <= lastTimestamp {
            // Nonmonotonic or stale history can never complete a gesture.
            // Preserve the high-water mark. Even a stale down proves the
            // input may still be held; only a fresh release can clear it.
            switch observation {
            case .keyEdge(let code, true, _):
                setKey(code, down: true)
            case .buttonEdge(let button, true, _):
                if button < 64 { heldButtons |= UInt64(1) << Int(button) }
                else { hasUnrepresentedHeldButton = true }
            default: break // Stale releases never clear custody.
            }
            poison()
            return nil
        }
        lastTimestamp = now
        if observation == .ownFeedback {
            // Like a context reset: a prior neutral baseline still permits a
            // fresh first down; down or poisoned history still needs recovery.
            reset()
            return nil
        }
        switch observation {
        case .keyEdge(let code, let isDown, let neutral):
            setKey(code, down: isDown)
            poison()
            if neutral && !hasHeldInput { state = .idle }
            return nil
        case .buttonEdge(let button, let isDown, let neutral):
            guard button < 64 else {
                // No representable release can prove this button is up.
                // Only a new stream baseline can replace unknown custody.
                if isDown { hasUnrepresentedHeldButton = true }
                poison()
                return nil
            }
            let mask = UInt64(1) << Int(button)
            if isDown { heldButtons |= mask } else { heldButtons &= ~mask }
            poison()
            if neutral && !hasHeldInput { state = .idle }
            return nil
        default: break
        }
        guard !bindings.isEmpty else {
            poison()
            switch observation {
            case .trackedEdge(_, false, true), .otherModifier(true), .interference(true):
                if !hasHeldInput { state = .idle }
            default: break
            }
            return nil
        }
        switch observation {
        case .unknown:
            poison()
            return nil
        case .otherModifier(let neutral), .interference(let neutral):
            poison()
            if neutral && !hasHeldInput { state = .idle }
            return nil
        case .keyEdge, .buttonEdge, .ownFeedback:
            return nil // handled above, even while no binding is installed
        case .trackedEdge(let modifier, let isDown, let alone):
            return observeTracked(modifier, isDown: isDown, alone: alone, now: now)
        }
    }

    private mutating func observeTracked(_ modifier: ActivationGestureModifier, isDown: Bool,
                                         alone: Bool, now: UInt64) -> ModifierActivationGesture? {
        guard alone, !hasHeldInput else {
            poison()
            return nil
        }
        switch (state, isDown) {
        case (.needsNeutral, false):
            // A release never completes a tap whose press was not observed.
            // It leaves nothing held, which is an observed neutral state.
            state = .idle
            return nil
        case (.needsNeutral, true) where !permitsInitialDown:
            return nil
        case (.needsNeutral, true), (.idle, true):
            // A consistent side-decoded down whose own state shows nothing
            // else held proves the prior state was neutral: only this key
            // changed. The first tap after startup is therefore not lost.
            state = gestureModifiers.contains(modifier) ? .down(modifier, at: now, completedTaps: 0) : .idle
            return nil
        case (.idle, false):
            // Release without an observed press: unknown history.
            state = .idle
            return nil
        case (.awaitingSecondTap(let held, let releasedAt), true):
            guard held == modifier, now - releasedAt <= timing.maximumInterTapNanoseconds else {
                // A late or different press begins a fresh first tap.
                state = .idle
                return observeTracked(modifier, isDown: true, alone: true, now: now)
            }
            state = .down(modifier, at: now, completedTaps: 1)
            return nil
        case (.awaitingSecondTap, false):
            state = .idle
            return nil
        case (.down, true):
            // A repeated or second down without release is never a tap.
            poison()
            return nil
        case (.down(let held, let pressedAt, let taps), false):
            guard held == modifier, now - pressedAt <= timing.maximumHoldNanoseconds else {
                state = .idle
                return nil
            }
            let completed = taps + 1
            if let gesture = gesture(for: modifier), gesture.tap == .singleTap, completed == 1 {
                state = .idle
                return gesture
            }
            if let gesture = gesture(for: modifier), gesture.tap == .doubleTap {
                if completed == 2 {
                    state = .idle
                    return gesture
                }
                state = .awaitingSecondTap(modifier, releasedAt: now)
                return nil
            }
            state = .idle
            return nil
        }
    }

    private var gestureModifiers: Set<ActivationGestureModifier> { Set(bindings.all.map(\.modifier)) }

    private func gesture(for modifier: ActivationGestureModifier) -> ModifierActivationGesture? {
        bindings.all.first { $0.modifier == modifier }
    }
}
