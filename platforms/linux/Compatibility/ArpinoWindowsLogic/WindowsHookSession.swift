import Foundation
import MerisiCore

// MARK: - The runtime calls the hook makes

/// What the gesture recognizer needs from the runtime's armed context. Core's
/// `ActivationGestureContext` cannot be built outside Core, so the session is
/// generic over this and tests use their own context type.
public protocol WindowsHookGestureContext: Equatable {
    var bindings: ActivationGestureBindings { get }
}

extension ActivationGestureContext: WindowsHookGestureContext {}

/// Exactly the `AppRuntime` calls `MacActivationTap` makes, with the same
/// signatures, so the native unit can write
/// `extension AppRuntime: WindowsHookRuntime {}` with an empty body.
///
/// `activationGestureContext` is not in the unit's list but the Mac gesture
/// monitor reads it on every observation (MacActivationTap.swift:1025), so it
/// is part of the contract. The two associated types exist because Core's
/// context and input-start token have no public initializer, so a test fake
/// could not otherwise return them.
public protocol WindowsHookRuntime: AnyObject {
    associatedtype GestureContext: WindowsHookGestureContext
    associatedtype InputStartToken

    var activationGestureContext: GestureContext? { get }
    var activationClockNanoseconds: UInt64 { get }
    func handleInput(
        _ event: NormalizedInputEvent,
        pointerLocation: @autoclosure () -> DesktopPoint?
    ) -> InputRouting
    func handleModifierGesture(
        _ gesture: ModifierActivationGesture,
        context: GestureContext,
        release: ModifierGestureRelease,
        pointerLocation: @autoclosure () -> DesktopPoint?
    ) -> Bool
    func modifierStateChanged()
    func inputObservedWithoutRouting()
    func issueInputStartToken() -> InputStartToken?
    func permitsInputStart(_ token: InputStartToken) -> Bool
    func inputStreamDisconnected(
        failure: RuntimeSafetyFailure,
        emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?
    ) -> Bool
}

// Compile-time proof that the real runtime already fits.
extension AppRuntime: WindowsHookRuntime {}

// MARK: - Verdict

/// Something the native side must do besides returning pass or consume.
public enum WindowsHookInstruction: Equatable, Sendable {
    /// A key was consumed while a Windows key or Alt is held. Releasing that
    /// modifier alone would open the Start menu or focus the menu bar, so the
    /// native side injects a harmless key tagged with Arpino's marker before
    /// the modifier's release passes through.
    case suppressMenuActivation
}

public struct WindowsHookVerdict: Equatable, Sendable {
    public var routing: InputRouting
    public var instructions: [WindowsHookInstruction]
    /// nil: no change. true: a tap may be in progress, so the native side
    /// watches the mouse (a click or scroll cancels the tap, as on the Mac).
    /// false: stop watching. The mouse hook runs only between the two, so an
    /// idle Arpino sees no mouse traffic at all.
    public var watchPointer: Bool?

    public init(
        routing: InputRouting, instructions: [WindowsHookInstruction] = [],
        watchPointer: Bool? = nil
    ) {
        self.routing = routing
        self.instructions = instructions
        self.watchPointer = watchPointer
    }

    public static let passThrough = WindowsHookVerdict(routing: .passThrough)
}

// MARK: - Pointer events seen while a tap may be in progress

/// One mouse button edge or scroll, from the low-level mouse hook, reduced to
/// what the gesture recognizer needs. Mac counterpart: the pointer cases of
/// `MacInputEventAdapter.modifierGestureObservation` (left 0, right 1, other
/// by button number; scroll is "interference").
public struct WindowsPointerObservation: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Button index as the Mac numbers them: left 0, right 1, middle 2,
        /// X1 3, X2 4.
        case button(index: UInt8, isDown: Bool)
        case scroll
    }

    /// LLMHF_INJECTED
    public static let LLMHF_INJECTED: UInt32 = 0x01

    /// What a low-level mouse message means to the gesture recognizer, or nil
    /// for messages that never cancel a tap (movement). `mouseData` is the
    /// hook structure's field: for the X buttons its high word says which.
    public static func kind(forMessage message: UInt32, mouseData: UInt32) -> Kind? {
        switch message {
        case 0x0201: .button(index: 0, isDown: true)   // WM_LBUTTONDOWN
        case 0x0202: .button(index: 0, isDown: false)  // WM_LBUTTONUP
        case 0x0204: .button(index: 1, isDown: true)   // WM_RBUTTONDOWN
        case 0x0205: .button(index: 1, isDown: false)  // WM_RBUTTONUP
        case 0x0207: .button(index: 2, isDown: true)   // WM_MBUTTONDOWN
        case 0x0208: .button(index: 2, isDown: false)  // WM_MBUTTONUP
        case 0x020B, 0x020C:                           // WM_XBUTTONDOWN, WM_XBUTTONUP
            switch UInt16(truncatingIfNeeded: mouseData >> 16) {
            case 1: .button(index: 3, isDown: message == 0x020B)
            case 2: .button(index: 4, isDown: message == 0x020B)
            // A button this build has no number for still cancels a tap.
            default: .scroll
            }
        case 0x020A, 0x020E: .scroll                   // WM_MOUSEWHEEL, WM_MOUSEHWHEEL
        default: nil
        }
    }

    public var kind: Kind
    /// Posted by Arpino itself (marker on an injected event).
    public var isOwnFeedback: Bool

    public init(kind: Kind, isOwnFeedback: Bool = false) {
        self.kind = kind
        self.isOwnFeedback = isOwnFeedback
    }

    /// From the fields of `MSLLHOOKSTRUCT`. Same rule as the key translator:
    /// injected and carrying the marker.
    public init(kind: Kind, flags: UInt32, extraInfo: UInt, ownMarker: UInt) {
        self.init(
            kind: kind,
            isOwnFeedback: flags & Self.LLMHF_INJECTED != 0 && extraInfo == ownMarker)
    }
}

// MARK: - Session

/// The per-event sequence the hook thread runs.
///
/// Order of runtime calls in `MacActivationTapEventRouter.route`
/// (MacActivationTap.swift), reproduced by `process`:
///  1. Tap disabled (1101-1105): gestures.reset(), then the failure report,
///     which ends in `runtime.inputStreamDisconnected(failure: .tapFailure)`
///     (fail() 604-616, report() 925-935); the event is returned. See
///     `hookWasLost`.
///  2. Modifier change, `flagsChanged` (1107-1115): `runtime.modifierStateChanged()`
///     first, then observeGesture, whose monitor (1023-1043) reads
///     `runtime.activationGestureContext`, feeds the recognizer and, if it
///     recognised a gesture, calls `runtime.handleModifierGesture`. The event
///     is always returned unchanged.
///  3. Pointer events (1116-1121): not applicable to a keyboard hook.
///  4. Key down or up (1128-1133): observeGesture first, before the key is
///     mapped (so an unmapped key also cancels a gesture). The observation
///     uses the translator's key identity, as the Mac uses the raw key code.
///  5. A key with no mapping (1134-1138): `runtime.inputObservedWithoutRouting()`
///     and pass through.
///  6. A mapped key (1140-1143): `runtime.handleInput`; `.consume` drops the
///     event. Arpino's own marked events take this same path with
///     eligibility `.merisiFeedback`; only their gesture observation differs
///     (`.ownFeedback`, MacInputEventAdapter.swift:151-155).
///
/// Start and stop (346-385, 467-480) are `issueInputStartToken`,
/// `permitsInputStart` and `stop`.
///
/// Left out on purpose: the Mac's tap-disable diagnostic plumbing
/// (`tryTapDisableDiagnosticState`, `armTapDisableDisconnectCausality`,
/// `takeTapDisableDisconnectRecord`). It is a test instrument for the Mac tap
/// and has no Windows counterpart.
///
/// Not mirrored: the opening-tap hold (MacOpeningTapHold) acts on the bindings
/// the app gives the runtime, not on the tap, so it lives in the app.
///
/// A value used only on the hook thread. `stop`, `hookWasLost`,
/// `hookWasReinstalled` and `restartGestures` must be called on that thread
/// too. After a reinstall the native side must call
/// `WindowsKeyEventTranslator.resynchronize` and `restartGestures` before the
/// next event.
public struct WindowsHookSession<Runtime: WindowsHookRuntime> {
    /// A decision this slow is a fault: Windows removes a hook whose callback
    /// exceeds its limit (300 ms by default, 1,000 ms at most), so 100 ms
    /// leaves a wide margin. It is only reported, never acted on here: the
    /// time is already spent, and changing the verdict would make the
    /// application and Core disagree about who owns the key. The report lets
    /// the app decide to stop the hook.
    public static var slowDecisionThresholdNanoseconds: UInt64 { 100_000_000 }

    private let runtime: Runtime
    private let nowNanoseconds: () -> UInt64
    /// Measures how long a decision takes. Separate from the event timeline
    /// because that clock is the tick count, whose resolution is about 16 ms.
    private let durationClock: () -> UInt64
    private let pointerLocation: @Sendable () -> DesktopPoint?
    private let recheckPointer: @Sendable () -> DesktopPoint?
    private let inputSequence = GestureInputSequence()
    private let onSlowDecision: (UInt64) -> Void

    /// The slowest decision seen so far.
    public private(set) var worstDecisionNanoseconds: UInt64 = 0
    public private(set) var isHookLost = false

    // Gesture monitor state (the Mac's MacModifierGestureMonitor).
    private var recognizer = ModifierGestureRecognizer()
    private var context: Runtime.GestureContext?
    private var baselineCutoff: UInt64?
    // Win or Alt holds that already got a `suppressMenuActivation`.
    private var menuSuppressed: Set<PortableModifier> = []
    // Whether the native side was last told to watch the mouse. The native
    // side reads it after a restart, which reports no verdict.
    public private(set) var pointerWatching = false
    // Mouse buttons the user holds, as seen by the mouse hook (bit per button
    // index) or by the baseline at a restart. The pointer is watched until
    // every one of them is up, or the recognizer would never see the release.
    private var observedButtons: UInt64 = 0
    // Reads the buttons physically down right now (the native side samples
    // them), so a button held before a tap began is known too.
    private let sampleHeldButtons: () -> UInt64
    // Keys pressed while AltGr was held. They went to the user's program, so
    // their release does too, even after AltGr is up.
    private var altGrPassedKeys: Set<String> = []
    // What the pointer events report as "no modifier held": the last state the
    // keyboard side showed (the mouse hook carries no modifier flags).
    private var modifiersNeutral = true
    private var altGrHeld = false
    // A key other than a modifier went down since Right Alt last went down.
    // Then the release is the end of a chord (Right Alt+Tab), not a lone tap.
    private var keyDownSinceRightAlt = false

    public init(
        runtime: Runtime,
        nowNanoseconds: @escaping () -> UInt64,
        durationClock: (() -> UInt64)? = nil,
        pointerLocation: @escaping @Sendable () -> DesktopPoint? = { nil },
        recheckPointer: (@Sendable () -> DesktopPoint?)? = nil,
        sampleHeldButtons: @escaping () -> UInt64 = { 0 },
        onSlowDecision: @escaping (UInt64) -> Void = { _ in }
    ) {
        self.sampleHeldButtons = sampleHeldButtons
        self.runtime = runtime
        self.nowNanoseconds = nowNanoseconds
        self.durationClock = durationClock ?? nowNanoseconds
        self.pointerLocation = pointerLocation
        // A window lookup can finish on a different thread. Only the first
        // read may perform input-thread setup such as Linux's keyboard grab.
        self.recheckPointer = recheckPointer ?? pointerLocation
        self.onSlowDecision = onSlowDecision
    }

    // MARK: Per event

    public mutating func process(_ translation: WindowsKeyTranslation, observeKeyOnly: Bool = false) -> WindowsHookVerdict {
        let number = inputSequence.publish()
        // After the hook is lost nothing may be consumed and the runtime has
        // already been told; fail open.
        guard !isHookLost else { return .passThrough }
        var verdict = timed { session -> WindowsHookVerdict in
            // A passive listener has already passed this shortcut through.
            // Keep its real edges in the gesture history without activating
            // on key-down or teaching Core it owns the key's release.
            if observeKeyOnly, case .key(let event, let identity) = translation {
                if event.phase == .down { session.keyDownSinceRightAlt = true }
                session.observe(session.keyObservation(event, identity: identity), at: event.timestampNanoseconds)
                session.runtime.inputObservedWithoutRouting()
                return .passThrough
            }
            return session.decide(translation, number: number)
        }
        // Where the recognizer stands after this event decides the mouse watch.
        if let watching = pointerWatchChange() { verdict.watchPointer = watching }
        return verdict
    }

    /// A mouse button or scroll while a tap may be in progress. Never changes
    /// what passes: the native side always lets the event through. Mac
    /// counterpart: the pointer branch of `MacActivationTapEventRouter.route`
    /// (observed only to cancel a partial gesture, and counted as input for
    /// dropping protected control names).
    ///
    /// Returns the new watch state when it changed (false: the last held
    /// button came up and no tap is in progress, so the mouse hook can go).
    @discardableResult
    public mutating func observePointer(
        _ event: WindowsPointerObservation, timestampNanoseconds: UInt64
    ) -> Bool? {
        inputSequence.publish()
        guard !isHookLost else { return nil }
        timed { session in
            session.runtime.inputObservedWithoutRouting()
            if !event.isOwnFeedback, case .button(let index, let isDown) = event.kind, index < 64 {
                if isDown { session.observedButtons |= UInt64(1) << UInt64(index) }
                else { session.observedButtons &= ~(UInt64(1) << UInt64(index)) }
            }
            session.observe(
                session.pointerObservation(event), at: timestampNanoseconds)
        }
        return pointerWatchChange()
    }

    /// The native side could not install the mouse hook it was asked for, so a
    /// click or scroll during this tap would go unseen and releasing the
    /// modifier could open the grid. The tap in progress is cancelled (history
    /// becomes unknown, a fresh neutral state is needed); keys keep passing.
    /// The next tap asks for the mouse again.
    @discardableResult
    public mutating func pointerWatchUnavailable() -> Bool? {
        guard !isHookLost else { return nil }
        inputSequence.publish()
        // Time 0 never advances the recognizer's high-water mark, so later
        // events keep their place; the observation poisons either way.
        observe(.unknown, at: 0)
        return pointerWatchChange()
    }

    /// The mouse is watched while a tap may be in progress and while a button
    /// that was seen going down is still down.
    private mutating func pointerWatchChange() -> Bool? {
        let watching = recognizerIsFollowingTap || observedButtons != 0
        guard watching != pointerWatching else { return nil }
        pointerWatching = watching
        return watching
    }

    /// Runs one decision and keeps the time it took.
    private mutating func timed<T>(_ body: (inout Self) -> T) -> T {
        let started = durationClock()
        let result = body(&self)
        let finished = durationClock()
        let elapsed = finished >= started ? finished - started : 0
        worstDecisionNanoseconds = max(worstDecisionNanoseconds, elapsed)
        if elapsed >= Self.slowDecisionThresholdNanoseconds {
            onSlowDecision(elapsed)
        }
        return result
    }

    /// A tracked modifier is down, or waiting for its second tap.
    private var recognizerIsFollowingTap: Bool {
        switch recognizer.state {
        case .down, .awaitingSecondTap: true
        case .needsNeutral, .idle: false
        }
    }

    private func pointerObservation(_ event: WindowsPointerObservation) -> ModifierGestureObservation {
        if event.isOwnFeedback { return .ownFeedback }
        switch event.kind {
        case .button(let index, let isDown):
            return .buttonEdge(button: index, isDown: isDown, modifiersNeutral: modifiersNeutral)
        case .scroll:
            return .interference(neutral: modifiersNeutral)
        }
    }

    // The hook delivers the release synchronously. Capture the kernel clock
    // and pointer before any runtime calls that can wait. Windows event ticks
    // remain exclusively on the recognizer's timeline.
    private func releaseEvidence(
        for change: WindowsModifierChange, number: UInt64
    ) -> (ModifierGestureRelease, DesktopPoint)? {
        guard !change.isDown, change.eligibility == .eligibleSessionInput,
              Self.gestureModifier(for: change.key) != nil, recognizerIsFollowingTap
        else { return nil }
        return evidence(number: number)
    }

    public var shortcutButtonsAreUp: Bool { !isHookLost && observedButtons == 0 && sampleHeldButtons() == 0 }

    public func releasedShortcutEvidence() -> (ModifierGestureRelease, DesktopPoint)? {
        guard shortcutButtonsAreUp, modifiersNeutral else { return nil }
        return evidence(number: inputSequence.publish())
    }

    private func evidence(number: UInt64) -> (ModifierGestureRelease, DesktopPoint)? {
        let observed = runtime.activationClockNanoseconds
        guard let point = pointerLocation(), point.isFinite else { return nil }
        // The portable hook has logical points only. Require the original
        // point to remain unchanged when Core checks the release display.
        let release = ModifierGestureRelease(
            observedAtNanoseconds: observed,
            pointerIsOnReleaseDisplay: { [recheckPointer] in recheckPointer() == point },
            input: GestureInputMark(sequence: inputSequence, number: number))
        return (release, point)
    }

    private mutating func decide(_ translation: WindowsKeyTranslation, number: UInt64) -> WindowsHookVerdict {
        switch translation {
        case .key(let event, let identity):
            return decideKey(event, identity: identity)
        case .modifierChanged(let change):
            let evidence = releaseEvidence(for: change, number: number)
            // Mac flagsChanged: modifierStateChanged, then the gesture
            // observation; the event always passes.
            runtime.modifierStateChanged()
            // A lone tap of Right Alt passes down and up with nothing between,
            // which Windows reads as an Alt tap and focuses the program's menu
            // bar. The harmless key must go in before the release passes, so
            // it is asked for there; at the press it would be sent ahead of the
            // press itself. A hold that already got one (a consumed key while
            // Alt was held) needs no second, and neither does a chord (another
            // key went down while Alt was held): Windows does not treat that
            // as an Alt tap.
            if change.key == .rightAlt, change.isDown, change.eligibility != .merisiFeedback {
                keyDownSinceRightAlt = false
            }
            let releasesBoundAlt = change.key == .rightAlt && !change.isDown
                && change.eligibility != .merisiFeedback
                && !menuSuppressed.contains(.alt)
                && !keyDownSinceRightAlt
            releaseMenuHolds(keeping: change.modifiers)
            if change.eligibility != .merisiFeedback {
                modifiersNeutral = change.heldModifiers.isEmpty && !altGrHeld
            }
            observe(
                modifierObservation(change), at: change.timestampNanoseconds, evidence: evidence)
            if releasesBoundAlt,
               context?.bindings.all.contains(where: { $0.modifier == .rightAlt }) == true {
                return WindowsHookVerdict(
                    routing: .passThrough, instructions: [.suppressMenuActivation])
            }
            return .passThrough
        case .altGr(let change):
            altGrHeld = change.isDown
            modifiersNeutral = !change.isDown && change.heldModifiers.isEmpty
            runtime.modifierStateChanged()
            releaseMenuHolds(keeping: change.modifiers)
            // AltGr is a modifier that is not a tracked tap key. Going down it
            // cancels any gesture (even a Right Control one, or one begun by
            // the layout's Left Control); it can never complete one.
            observe(
                change.eligibility == .merisiFeedback
                    ? .ownFeedback
                    : .otherModifier(neutral: change.isDown ? false : change.heldModifiers.isEmpty),
                at: change.timestampNanoseconds)
            return .passThrough
        case .altGrCompanion, .heldRepeat:
            // No state changed: the Mac gets no flagsChanged for these either.
            return .passThrough
        case .unmapped(let key):
            if key.isDown, key.eligibility != .merisiFeedback { keyDownSinceRightAlt = true }
            // Same as the Mac router for a key with no mapping: the gesture
            // sees the raw key edge, then the runtime is told and the key passes.
            observe(
                key.eligibility == .merisiFeedback
                    ? .ownFeedback
                    : .keyEdge(
                        code: key.identity, isDown: key.isDown,
                        modifiersNeutral: key.modifiers.isEmpty && !altGrHeld),
                at: key.timestampNanoseconds)
            runtime.inputObservedWithoutRouting()
            return .passThrough
        }
    }

    private mutating func decideKey(
        _ event: NormalizedInputEvent, identity: UInt16
    ) -> WindowsHookVerdict {
        if event.phase == .down, event.eligibility != .merisiFeedback { keyDownSinceRightAlt = true }
        observe(keyObservation(event, identity: identity), at: event.timestampNanoseconds)
        if passesThroughWithAltGr(event) {
            // AltGr is held: the key belongs to the user's program (it types a
            // character), and the translator gives it no modifiers, so Core
            // would read AltGr+E as a bare E. Like an unmapped key it is only
            // observed. Its release is passed on the same way, below.
            runtime.inputObservedWithoutRouting()
            return .passThrough
        }
        let routing = runtime.handleInput(event, pointerLocation: pointerLocation())
        guard routing == .consume else { return .passThrough }
        var instructions: [WindowsHookInstruction] = []
        // Arpino's own marked events never trigger more injection.
        if event.eligibility != .merisiFeedback {
            let holds = event.modifiers.intersection([.meta, .alt])
            if !holds.isSubset(of: menuSuppressed) {
                menuSuppressed.formUnion(holds)
                instructions = [.suppressMenuActivation]
            }
        }
        return WindowsHookVerdict(routing: .consume, instructions: instructions)
    }

    /// A key pressed while AltGr is held, or the release of one that was.
    /// A repeat of a key that was down before AltGr is not one of those: Core
    /// may have consumed it, so it is still routed. Arpino's own events are
    /// never held back.
    private mutating func passesThroughWithAltGr(_ event: NormalizedInputEvent) -> Bool {
        guard event.eligibility != .merisiFeedback else { return false }
        if event.phase == .up { return altGrPassedKeys.remove(event.physicalKey) != nil }
        if altGrPassedKeys.contains(event.physicalKey) { return true }
        guard altGrHeld, !event.isRepeat else { return false }
        altGrPassedKeys.insert(event.physicalKey)
        return true
    }

    private mutating func releaseMenuHolds(keeping held: Set<PortableModifier>) {
        menuSuppressed.formIntersection(held)
    }

    // MARK: Gesture monitor (MacModifierGestureMonitor.observe, 1023-1043)

    private mutating func observe(
        _ observation: ModifierGestureObservation, at timestamp: UInt64,
        evidence: (ModifierGestureRelease, DesktopPoint)? = nil
    ) {
        let current = runtime.activationGestureContext
        if current != context {
            context = current
            recognizer.install(current?.bindings ?? .none)
        }
        if let cutoff = baselineCutoff, timestamp > cutoff {
            baselineCutoff = nil
            recognizer.reset() // stream cutover; known held input survives
        }
        // Always observe, including while the runtime has disarmed bindings.
        let gesture = recognizer.observe(observation, timestampNanoseconds: timestamp)
        guard baselineCutoff == nil, let current, let gesture, let (release, point) = evidence else { return }
        _ = runtime.handleModifierGesture(
            gesture, context: current, release: release, pointerLocation: point)
    }

    /// Windows Right Control and Right Alt sit where the Mac's Right Command
    /// and Right Option sit, right of the space bar, and have their own
    /// Windows gesture modifiers and labels.
    private static func gestureModifier(for key: WindowsModifierKey) -> ActivationGestureModifier? {
        switch key {
        case .rightControl: .rightControl
        case .rightAlt: .rightAlt
        default: nil
        }
    }

    private func modifierObservation(_ change: WindowsModifierChange) -> ModifierGestureObservation {
        // Same order as MacInputEventAdapter.modifierGestureObservation:
        // own feedback first, then tracked or other.
        if change.eligibility == .merisiFeedback { return .ownFeedback }
        if let tracked = Self.gestureModifier(for: change.key) {
            // A mouse button already held when the tap begins (a drag in
            // progress) is another held input: the press is no tap. The
            // recognizer cannot know of a button the mouse hook never saw.
            if change.isDown, sampleHeldButtons() != 0 { return .otherModifier(neutral: false) }
            // Alone: no side-specific modifier but this one is held.
            // AltGr is not in the held set, so it is checked on its own.
            let alone = change.heldModifiers.subtracting([change.key]).isEmpty && !altGrHeld
            return .trackedEdge(tracked, isDown: change.isDown, alone: alone)
        }
        return .otherModifier(neutral: change.heldModifiers.isEmpty && !altGrHeld)
    }

    private func keyObservation(
        _ event: NormalizedInputEvent, identity: UInt16
    ) -> ModifierGestureObservation {
        if event.eligibility == .merisiFeedback { return .ownFeedback }
        return .keyEdge(
            code: identity, isDown: event.phase == .down,
            modifiersNeutral: event.modifiers.isEmpty && !altGrHeld)
    }

    // MARK: Stream baseline and reset

    /// A new stream baseline after the hook starts or is reinstalled
    /// (MacModifierGestureMonitor.restart, 1006-1014). Events at or before
    /// `cutoffNanoseconds` cannot complete a gesture.
    public mutating func restartGestures(
        heldKeyIdentities: [UInt16], heldButtonMask: UInt64 = 0,
        modifiersNeutral: Bool, cutoffNanoseconds: UInt64
    ) {
        inputSequence.publish()
        observedButtons = heldButtonMask
        altGrPassedKeys.removeAll()
        context = nil
        recognizer.install(.none)
        recognizer.restart(
            heldKeyCodes: heldKeyIdentities, heldButtonMask: heldButtonMask,
            modifiersNeutral: modifiersNeutral)
        baselineCutoff = cutoffNanoseconds
        self.modifiersNeutral = modifiersNeutral
        altGrHeld = false
        // A button held now keeps the pointer watched until it is released.
        pointerWatching = observedButtons != 0
    }

    /// MacModifierGestureMonitor.reset, 1016-1021.
    public mutating func resetGestures() {
        inputSequence.publish()
        context = nil
        recognizer.install(.none)
        pointerWatching = false
    }

    // MARK: Start, stop, loss

    public func issueInputStartToken() -> Runtime.InputStartToken? {
        runtime.issueInputStartToken()
    }

    public func permitsInputStart(_ token: Runtime.InputStartToken) -> Bool {
        runtime.permitsInputStart(token)
    }

    /// The system removed the hook (a callback that ran too long, or the
    /// session changed). Mac equivalent: `.tapDisabledByTimeout` and
    /// `.tapDisabledByUserInput`. Reports the disconnect once until
    /// `hookWasReinstalled()`.
    public mutating func hookWasLost() {
        guard !isHookLost else { return }
        isHookLost = true
        resetGestures()
        menuSuppressed.removeAll()
        _ = runtime.inputStreamDisconnected(failure: .tapFailure, emergencyReleaseCommand: nil)
    }

    public mutating func hookWasReinstalled() {
        isHookLost = false
        resetGestures()
        menuSuppressed.removeAll()
    }

    /// The app stops the hook on purpose (MacActivationTap.stop, 467-480).
    /// `disconnectingRuntime: false` is the interactive-settings and explicit
    /// pause stop, where the runtime has already done its own cleanup.
    public mutating func stop(
        disconnectingRuntime: Bool = true,
        emergencyReleaseCommand: RuntimeEmergencyReleaseCommand? = nil
    ) {
        resetGestures()
        menuSuppressed.removeAll()
        if disconnectingRuntime {
            _ = runtime.inputStreamDisconnected(
                failure: .tapFailure, emergencyReleaseCommand: emergencyReleaseCommand)
        }
    }
}
