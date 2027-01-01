import ArpinoCore
import ArpinoWindowsLogic
import Foundation
import MerisiCore

extension ArpinoCore.KeyModifier {
    init?(_ modifier: PortableModifier) {
        switch modifier {
        case .control: self = .control
        case .shift: self = .shift
        case .alt: self = .option
        case .meta: self = .command
        case .function: return nil
        }
    }
    var host: PortableModifier {
        switch self {
        case .control: .control
        case .shift: .shift
        case .option: .alt
        case .command: .meta
        }
    }
}

extension ArpinoCore.KeyChord {
    init(_ chord: InputChord) {
        self.init(physicalKey: chord.physicalKey, modifiers: Set(chord.modifiers.compactMap(ArpinoCore.KeyModifier.init)))
    }
    var host: InputChord { .init(physicalKey: physicalKey, modifiers: Set(modifiers.map(\.host))) }
}

/// The pointer worker reads this state without calling into the event loop.
/// Linux forwards physical modifiers to the compositor, so never turn a
/// changed modifier chord into a different, unmodified click.
final class LinuxPressedKeys: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Set<String> = []
    private var modifiers: Set<ArpinoCore.KeyModifier> = []
    func reset(_ keys: [UInt16] = []) {
        lock.withLock { held = Set(keys.compactMap(LinuxKeyTable.name)); modifiers = [] }
    }
    func changed(_ key: String, down: Bool) {
        lock.withLock { if down { held.insert(key) } else { held.remove(key) } }
    }
    func changed(_ flags: Set<PortableModifier>) {
        lock.withLock { modifiers = Set(flags.compactMap(ArpinoCore.KeyModifier.init)) }
    }
    func isDown(_ key: String) -> Bool { lock.withLock { held.contains(key) } }
    func matches(_ flags: Set<ArpinoCore.KeyModifier>) -> Bool { lock.withLock { modifiers == flags } }
}

/// A fresh session is made on each evdev connection. Shortcut changes retire
/// taps that began under the previous bindings before any keyboard is taken.
public final class LinuxCoreInput: @unchecked Sendable {
    public let runtime: ArpinoCore.AppRuntime
    let keys: LinuxPressedKeys
    private let lock = NSLock()
    private var bindings: ArpinoCore.ActivationShortcuts?
    private var revision: UInt64 = 0
    private var recording = false
    private let isFindingWindow: @Sendable () -> Bool
    public var isOpen: Bool { runtime.snapshot.phase == .modeOpen || isFindingWindow() }

    init(runtime: ArpinoCore.AppRuntime, keys: LinuxPressedKeys,
         isFindingWindow: @escaping @Sendable () -> Bool = { false }) {
        self.isFindingWindow = isFindingWindow
        self.runtime = runtime
        self.keys = keys
    }

    func update(_ shortcuts: ArpinoCore.ActivationShortcuts?) {
        lock.withLock { bindings = shortcuts; revision &+= 1 }
    }

    public func setRecording(_ value: Bool) {
        lock.withLock { recording = value; revision &+= 1 }
        runtime.setKeyRecording(value)
    }

    fileprivate var active: (bindings: ArpinoCore.ActivationShortcuts, revision: UInt64)? {
        guard [.ready, .modeOpen].contains(runtime.snapshot.phase) else { return nil }
        return lock.withLock { recording ? nil : bindings.map { ($0, revision) } }
    }

    public func session(
        now: @escaping () -> UInt64,
        takeAndLocate: @escaping @Sendable () -> MerisiCore.DesktopPoint?,
        heldButtons: @escaping () -> UInt64,
        onSlowDecision: @escaping (UInt64) -> Void
    ) -> any LinuxDeviceSession {
        LinuxCoreSession(input: self, now: now, takeAndLocate: takeAndLocate,
                         heldButtons: heldButtons, onSlowDecision: onSlowDecision)
    }
}

private final class LinuxCoreSession: LinuxDeviceSession {
    typealias Gesture = ArpinoCore.ActivationGestureModifier
    typealias Modifier = ArpinoCore.KeyModifier
    private let input: LinuxCoreInput
    private let now: () -> UInt64
    private let takeAndLocate: @Sendable () -> MerisiCore.DesktopPoint?
    private let heldButtons: () -> UInt64
    private let onSlowDecision: (UInt64) -> Void
    private var taps = ModifierTapRecognizer()
    private var tapRevision: UInt64?
    private var cutoff: UInt64 = 0
    private var buttons: UInt64 = 0
    private var modifiers: Set<WindowsModifierKey> = []
    private var held: Set<UInt16> = []
    private var altGrKeys: Set<UInt16> = []
    private var lost = false
    private var suppressed: Set<PortableModifier> = []
    // Keep the event filter until the last observed release. Ending a tap
    // on mouse-down must not leave the button looking held forever.
    var pointerWatching: Bool { tapRevision != nil || buttons != 0 }
    var shortcutButtonsAreUp: Bool { !lost && buttons == 0 && heldButtons() == 0 }

    init(input: LinuxCoreInput, now: @escaping () -> UInt64,
         takeAndLocate: @escaping @Sendable () -> MerisiCore.DesktopPoint?,
         heldButtons: @escaping () -> UInt64, onSlowDecision: @escaping (UInt64) -> Void) {
        self.input = input
        self.now = now
        self.takeAndLocate = takeAndLocate
        self.heldButtons = heldButtons
        self.onSlowDecision = onSlowDecision
    }

    func opening(_ chord: InputChord) -> LinuxOpeningAction? {
        let key = ArpinoCore.KeyChord(chord)
        guard let active = input.active, active.bindings.mode(for: .press(key)) != nil else { return nil }
        return { [weak self] _, _ in
            guard let self, input.active?.revision == active.revision, !lost else { return }
            // KDE already received both edges. Route a single complete pair to
            // Core only after all shortcut keys were released and custody won.
            for phase in [ArpinoCore.KeyPhase.down, .up] {
                _ = input.runtime.handleKey(.init(physicalKey: key.physicalKey, phase: phase, modifiers: key.modifiers))
            }
        }
    }

    func releasedShortcutEvidence() -> (ModifierGestureRelease, MerisiCore.DesktopPoint)? {
        guard modifiers.isEmpty, held.isEmpty, shortcutButtonsAreUp,
              let point = takeAndLocate(), point.isFinite else { return nil }
        return (.init(observedAtNanoseconds: now()), point)
    }

    func restartGestures(heldKeyIdentities: [UInt16], heldButtonMask: UInt64,
                         modifiersNeutral: Bool, cutoffNanoseconds: UInt64) {
        taps = ModifierTapRecognizer()
        tapRevision = nil
        cutoff = cutoffNanoseconds
        held = Set(heldKeyIdentities)
        altGrKeys.formIntersection(held)
        buttons = heldButtonMask
        if modifiersNeutral { modifiers.removeAll() }
        input.keys.reset(heldKeyIdentities)
        suppressed.removeAll()
    }

    func process(_ translation: WindowsKeyTranslation, observeKeyOnly: Bool) -> WindowsHookVerdict {
        guard !lost else { return .passThrough }
        let start = now(), watching = pointerWatching
        defer {
            let elapsed = now() &- start
            if elapsed > 100_000_000 { onSlowDecision(elapsed) }
        }
        var result = WindowsHookVerdict.passThrough
        switch translation {
        case .modifierChanged(let change):
            modifiers = change.heldModifiers
            input.keys.changed(change.modifiers)
            suppressed.formIntersection(change.modifiers)
            observe(change)
        case .key(let event, let identity):
            let down = event.phase == .down
            // Keep the identity chosen at the first press through repeats and
            // release, whichever key comes up first. AltGr types in the app.
            if down && !event.isRepeat {
                if modifiers.contains(.rightAlt) { altGrKeys.insert(identity) }
                else { altGrKeys.remove(identity) }
            }
            let name = altGrKeys.contains(identity) ? nil : event.physicalKey
            if !down { altGrKeys.remove(identity) }
            observeKey(identity, down: down, at: event.timestampNanoseconds)
            input.keys.changed(event.physicalKey, down: down)
            if !observeKeyOnly, event.eligibility == .eligibleSessionInput {
                result = routeKey(identity, name: name, down: down, flags: event.modifiers, repeated: event.isRepeat)
            }
        case .unmapped(let key):
            observeKey(key.identity, down: key.isDown, at: key.timestampNanoseconds)
            if !observeKeyOnly, key.eligibility == .eligibleSessionInput {
                result = routeKey(key.identity, name: nil, down: key.isDown, flags: key.modifiers, repeated: key.isRepeat)
            }
        case .altGr, .altGrCompanion, .heldRepeat:
            _ = pointerWatchUnavailable()
        }
        if pointerWatching != watching { result.watchPointer = pointerWatching }
        return result
    }

    private func routeKey(_ identity: UInt16, name: String?, down: Bool,
                          flags: Set<PortableModifier>, repeated: Bool) -> WindowsHookVerdict {
        // Idle shortcuts are decided on release, after custody succeeds.
        guard input.isOpen || !down || (name == "Escape" && input.runtime.condition.releaseIsUnconfirmed)
        else { return .passThrough }
        // Like the Mac adapter, give an unbound key a distinct, non-bindable
        // name. Core needs to know it went to the app to cancel a pending click.
        let key = ArpinoCore.KeyEvent(
            physicalKey: name ?? "Key \(identity)", phase: down ? .down : .up,
            modifiers: Set(flags.compactMap(Modifier.init)), isRepeat: repeated,
            canBeRead: true, isBesideMouseButton: !shortcutButtonsAreUp)
        guard input.runtime.handleKey(key) == .consume else { return .passThrough }
        var result = WindowsHookVerdict.passThrough
        result.routing = .consume
        let menu = flags.intersection([.meta, .alt])
        if !menu.isSubset(of: suppressed) {
            result.instructions.append(.suppressMenuActivation)
            suppressed.formUnion(menu)
        }
        return result
    }

    private func observeKey(_ identity: UInt16, down: Bool, at time: UInt64) {
        if down { held.insert(identity) } else { held.remove(identity) }
        tapRevision = nil
        _ = taps.observe(.ordinary(.key(identity), isDown: down), at: time, isDown: { _ in down })
    }

    private func observe(_ change: WindowsModifierChange) {
        let previous = tapRevision
        tapRevision = nil
        let key: Gesture
        switch change.key {
        case .rightControl: key = .rightControl
        case .rightAlt: key = .rightOption
        case .rightWindows: key = .rightCommand
        case .rightShift: key = .rightShift
        default: taps = ModifierTapRecognizer(); return
        }
        guard change.timestampNanoseconds > cutoff, change.eligibility == .eligibleSessionInput,
              let active = input.active, held.isEmpty, shortcutButtonsAreUp,
              modifiers.subtracting([change.key]).isEmpty,
              [active.bindings.grid, active.bindings.quickMode, active.bindings.freeMode].contains(where: {
                  $0?.tap?.modifier == key
              }), change.isDown || previous == active.revision else { taps = ModifierTapRecognizer(); return }
        if change.isDown { tapRevision = active.revision }
        let gesture = taps.observe(.modifier(key, isDown: change.isDown, alone: true),
                                   at: change.timestampNanoseconds, isDown: { _ in false })
        guard let gesture, active.bindings.mode(for: .tap(gesture)) != nil,
              releasedShortcutEvidence() != nil, input.active?.revision == active.revision else { return }
        input.runtime.handleTap(gesture)
    }

    func observePointer(_ event: WindowsPointerObservation, timestampNanoseconds: UInt64) -> Bool? {
        guard !event.isOwnFeedback else { return nil }
        let wasWatching = pointerWatching
        if case .button(let index, let down) = event.kind, index < 64 {
            if down { buttons |= 1 << index } else { buttons &= ~(1 << index) }
        }
        tapRevision = nil
        taps = ModifierTapRecognizer()
        return wasWatching != pointerWatching ? pointerWatching : nil
    }

    func pointerWatchUnavailable() -> Bool? {
        let wasWatching = pointerWatching
        tapRevision = nil
        taps = ModifierTapRecognizer()
        return wasWatching != pointerWatching ? pointerWatching : nil
    }

    func hookWasLost() {
        guard !lost else { return }
        lost = true
        input.keys.reset()
        _ = input.runtime.inputStreamDisconnected()
    }

    func stop(disconnectingRuntime: Bool, emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?) {
        input.keys.reset()
        if disconnectingRuntime { hookWasLost() }
        lost = true
    }
}

public extension LinuxKeyboardLegends {
    static func installCore(plain: [String: String], shifted: [String: String]) {
        let legend = plain.isEmpty ? ArpinoCore.KeyLegend.unitedStates : ArpinoCore.KeyLegend.make([
            []: plain, [.shift]: shifted
        ])
        _ = ArpinoCore.KeyLegends.install(legend)
    }
}
