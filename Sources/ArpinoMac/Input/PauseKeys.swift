import ArpinoCore
import Carbon.HIToolbox
import Foundation
import os

/// The keys for Pause and Resume. They must work in every state, so Arpino gets them in two ways:
///
/// - While the keyboard listener runs, it takes them before every other app.
/// - While it is stopped, they are a hot key of macOS. After a Pause or a fault, that is the only way back from the
///   keyboard. It needs no permission. Arpino reserves the hot key, so that no other app gets it.
///
/// If another app has reserved the same keys before, macOS refuses them. They then pause Arpino, but do not resume it.
/// On a keyboard layout where they lock the Mac, Arpino leaves them alone.
@MainActor
public final class PauseKeys {
    private static let signature: OSType = 0x4152_504E // "ARPN"
    private let isDown: @MainActor (String) -> Bool
    private let after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private nonisolated let onMainThread: @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void
    private nonisolated let stop: @Sendable () -> Void
    private let action: @MainActor (_ hasStopped: Bool) -> Void
    private let now: @MainActor () -> TimeInterval
    private var handler: EventHandlerRef?
    private(set) var hotKey: EventHotKeyRef?
    private var chord: KeyChord?
    /// The same keys for the listener, which asks on its own thread.
    private struct Listening {
        /// Nil while the listener must let them pass.
        var chord: KeyChord?
        /// A press has stopped everything, and the main thread has not followed yet.
        var isBeingPaused = false
    }
    private nonisolated let listening = OSAllocatedUnfairLock(initialState: Listening())

    /// While a person records a key in Settings, that window gets these keys like all others.
    public var keyIsRecorded = false { didSet { update() } }
    /// While the menu is open, macOS holds hot keys back and hands them over when it closes. The Pause item shows the
    /// same keys and takes them at once.
    public var menuIsOpen = false { didSet { update() } }

    /// Whether macOS has given the hot key to Arpino. False if another app has reserved it. Nil before the first
    /// answer, and while the keys lock the Mac. The last answer counts while Arpino gives it up for a moment.
    private(set) var isRegistered: Bool?
    /// Whether another app has reserved these keys.
    public var areTaken: Bool { isRegistered == false }
    /// The keys, if they pause and resume.
    public var working: KeyChord? { isRegistered == true ? chord : nil }

    /// A press that has done its work, and its key is still down. The listener took it and then stopped, or the open
    /// menu took it, or it was recorded in Settings. Now the hot key is the first to see a repeat of it, and macOS
    /// reports that like a new press.
    private var isStillHeld = false
    /// When the last press had done its work, in seconds since the Mac started.
    private var lastActionEnd: TimeInterval = 0

    /// - Parameters:
    ///   - after: Runs a closure some seconds later.
    ///   - stop: Lets go of every button and key, and closes what is open. It runs on the thread of the listener.
    ///   - action: Does what the keys mean. It hears whether `stop` has run for this press.
    public convenience init(
        after: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void,
        stop: @escaping @Sendable () -> Void, action: @escaping @MainActor (_ hasStopped: Bool) -> Void
    ) {
        self.init(isDown: { MacInputEventAdapter.keyIsDown($0) }, after: after, stop: stop, action: action)
    }

    /// - Parameters:
    ///   - isDown: Whether the key with this name is held now.
    ///   - now: The seconds since the Mac started, without sleep.
    init(
        isDown: @escaping @MainActor (String) -> Bool,
        after: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void,
        onMainThread: @escaping @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void = { work in
            DispatchQueue.main.async { work() }
        },
        now: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        stop: @escaping @Sendable () -> Void, action: @escaping @MainActor (_ hasStopped: Bool) -> Void
    ) {
        self.isDown = isDown
        self.after = after
        self.onMainThread = onMainThread
        self.now = now
        self.stop = stop
        self.action = action
    }

    isolated deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
    }

    /// After a refusal, the same keys can be installed again. The other app may have quit.
    public func install(_ chord: KeyChord) {
        if chord != self.chord { unregister() }
        self.chord = chord
        update()
    }

    /// The same keys can lock the Mac on the new layout, or they do so no longer.
    public func keyboardLayoutChanged() { update() }

    /// Brings both ways in line with everything above.
    private func update() {
        let locksTheScreen = chord?.locksTheScreen == true
        let chord = keyIsRecorded || menuIsOpen || locksTheScreen ? nil : chord
        listening.withLock { $0.chord = chord }
        if let chord { register(chord) } else { unregister() }
        if locksTheScreen { isRegistered = nil }
    }

    // MARK: The listener

    /// The listener got this press. True if it must take the key.
    ///
    /// The main thread can be busy, and somebody who wants to stop Arpino does not wait for it. So everything has
    /// stopped when this returns, and no key after this one clicks. The action follows on the main thread. If the keys
    /// come again before that, it is still the same Pause.
    public nonisolated func take(_ press: KeyChord) -> Bool {
        let isNew = listening.withLock { listening -> Bool? in
            guard listening.chord == press else { return nil }
            defer { listening.isBeingPaused = true }
            return !listening.isBeingPaused
        }
        guard isNew == true else { return isNew != nil }
        stop()
        onMainThread { [self] in
            ignoreRepeats()
            act(hasStopped: true)
            listening.withLock { $0.isBeingPaused = false }
        }
        return true
    }

    private func act(hasStopped: Bool) {
        action(hasStopped)
        lastActionEnd = now()
    }

    // MARK: The hot key

    private func register(_ chord: KeyChord) {
        guard hotKey == nil else { return }
        isRegistered = false
        guard let keyCode = Self.keyCode(for: chord.physicalKey), installHandlerIfNeeded() else { return }
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        isRegistered = RegisterEventHotKey(
            keyCode, Self.carbonModifiers(chord.modifiers), id, GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &hotKey) == noErr
        ignoreRepeats()
    }

    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    private func installHandlerIfNeeded() -> Bool {
        if handler != nil { return true }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        return InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                let target = Unmanaged<PauseKeys>.fromOpaque(context).takeUnretainedValue()
                let time = PauseKeys.pressTime(of: event)
                // macOS calls this on the main thread.
                MainActor.assumeIsolated { target.hotKeyPressed(at: time) }
                return noErr
            },
            1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
    }

    /// When the keys of this event went down. Its own time only says when the main thread got to it. If macOS does not
    /// tell the time of the press, it counts as new.
    nonisolated static func pressTime(of event: EventRef) -> TimeInterval {
        CopyEventCGEvent(event).map { TimeInterval($0.takeRetainedValue().timestamp) / 1_000_000_000 } ?? .infinity
    }

    /// - Parameter time: When the keys went down. The main thread can have been busy since then.
    func hotKeyPressed(at time: TimeInterval) {
        // While a key stays down, macOS reports it only one time.
        if isStillHeld { return isStillHeld = false }
        // Somebody who sees nothing happen presses the keys again. That must not take back what the first press does.
        guard time >= lastActionEnd, !listening.withLock({ $0.isBeingPaused }) else { return }
        act(hasStopped: false)
    }

    /// If the key is down now, its press does not count again.
    private func ignoreRepeats() {
        isStillHeld = chord.map { isDown($0.physicalKey) } ?? false
        guard isStillHeld else { return }
        // A person needs longer than this to release a key and press it again. macOS does not say whether a press of
        // the hot key is a repeat. So if a macro presses the keys twice in this time, that counts as one press.
        after(0.02) { [weak self] in
            if let self, isStillHeld { ignoreRepeats() }
        }
    }

    static func keyCode(for physicalKey: String) -> UInt32? {
        MacInputEventAdapter.keyCodes[physicalKey].map(UInt32.init)
    }

    static func carbonModifiers(_ modifiers: Set<KeyModifier>) -> UInt32 {
        var flags: UInt32 = 0
        if modifiers.contains(.control) { flags |= UInt32(controlKey) }
        if modifiers.contains(.option) { flags |= UInt32(optionKey) }
        if modifiers.contains(.command) { flags |= UInt32(cmdKey) }
        if modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }
}
