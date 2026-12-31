import ArpinoWindowsLogic
import Foundation
import MerisiCore

public enum LinuxInputOutcome: Equatable, Sendable {
    case running
    /// Left Ctrl + Right Ctrl + Escape. Everything is already released.
    case emergency
    /// Arpino cannot be sure of a keyboard any more: one was unplugged, events
    /// were lost, or taking, giving back or sending failed. Everything is
    /// released, any session is over, and what was read but not decided on is
    /// to be thrown away. Listening has to start anew.
    case failed(code: Int32)
}

/// Everything the input thread decides, in order, for each event. The native
/// reader only moves bytes. Used on the input thread alone.
///
/// A session exists only while every keyboard there is, is Arpino's alone.
/// `prepareSession` is the only way in: it takes them all at this very moment,
/// or the tap is dropped. `reconcile` ends any session for which that is not
/// so, and a new or unreadable keyboard ends it at once. So during a session
/// every key edge comes from a keyboard that was at rest when it began, and
/// Core never hears of a key that belongs to the desktop.
public final class LinuxInputEngine {
    public let custody: LinuxKeyCustody
    public private(set) var session: any LinuxDeviceSession
    private var translator = LinuxKeyTranslator()
    private var chord = LinuxEmergencyChord()
    private let openings: AppRuntime?
    private let pauseRoute: LinuxPauseRoute?
    private var pendingShortcut: (binding: LinuxOpeningAction, pressed: UInt64)?
    private var shortcutKeys: Set<UInt16> = []
    var followingShortcut: Bool { pendingShortcut != nil }
    /// True while Core uses the keys, so they must not reach other programs.
    private let sessionNeedsKeyboard: () -> Bool
    /// Stops presses, moves and scrolling at once (`LinuxOutputGate.revoke`).
    private let revokeOutput: () -> Void
    private let watchPointer: (Bool) -> Void
    /// The mouse buttons that are down now.
    private let heldButtons: () -> UInt64
    /// Asks Core to close the grid, as a click elsewhere does. It may refuse,
    /// for example during a drag.
    private let closeSession: () -> Void
    private let interruptOnScroll: () -> Void
    private let onNote: (LinuxNote, Bool) -> Void
    private let now: () -> UInt64
    private var shown: Set<LinuxNote> = []
    /// Why the keyboards could not be taken for the session that was to open.
    private var takeFailure: Int32?
    /// When the event that is being decided on happened, and how long after it
    /// the keyboards were taken.
    private var eventTime: UInt64 = 0
    public private(set) var tookAfter: UInt64?
    /// A session was open when this event came, or its keyboards were taken
    /// since. Core asks for the pointer more than once, also while it holds its
    /// own locks, so `prepareSession` must not ask Core for this.
    private var isPrepared = false

    /// - Parameters:
    ///   - watchPointer: starts or stops reading mouse buttons and wheels.
    ///   - heldButtons: the mouse buttons that are down now.
    ///   - onNote: something keeps the grid closed (true), or no longer (false).
    public init(
        custody: LinuxKeyCustody, session: any LinuxDeviceSession,
        now: @escaping () -> UInt64, sessionNeedsKeyboard: @escaping () -> Bool,
        revokeOutput: @escaping () -> Void, watchPointer: @escaping (Bool) -> Void,
        heldButtons: @escaping () -> UInt64 = { 0 },
        closeSession: @escaping () -> Void = {}, interruptOnScroll: @escaping () -> Void = {},
        openings: AppRuntime? = nil, pauseRoute: LinuxPauseRoute? = nil,
        onNote: @escaping (LinuxNote, Bool) -> Void = { _, _ in }
    ) {
        self.custody = custody
        self.session = session
        self.now = now
        self.sessionNeedsKeyboard = sessionNeedsKeyboard
        self.revokeOutput = revokeOutput
        self.watchPointer = watchPointer
        self.heldButtons = heldButtons
        self.closeSession = closeSession
        self.interruptOnScroll = interruptOnScroll
        self.openings = openings
        self.pauseRoute = pauseRoute
        self.onNote = onNote
    }

    private func tell(_ note: LinuxNote, _ isOn: Bool) {
        guard shown.contains(note) != isOn else { return }
        if isOn { shown.insert(note) } else { shown.remove(note) }
        onNote(note, isOn)
    }

    // MARK: Keyboards coming and going

    /// A keyboard was opened. During a session it ends that session.
    /// - Parameter isExcluded: known to be a mouse as well, so never taken.
    public func attach(
        _ device: LinuxDeviceID, held: Set<UInt16>, isExcluded: Bool = false
    ) -> LinuxInputOutcome {
        custody.attach(device, held: held, isExcluded: isExcluded)
        // Already held when listening starts: that means stop, too.
        if chord.resynchronize(device: device, held: held) { return emergency() }
        // A mode can close just before hotplug while the original keyboard
        // is still taken for a matching key-up. Never leave the two
        // keyboards with different owners, even during that final wait.
        if sessionNeedsKeyboard() || custody.hasGrab { return cancel(code: Self.keyboardAppeared) }
        if !isExcluded { for code in held { translator.noteHeld(code, device: device) } }
        restartGestures()
        seeAnew()
        return .running
    }

    /// From this moment on Arpino sees everything on every device it has. A tap
    /// that began earlier may not have been alone, neither the one in progress
    /// nor one that was read and still waits to be decided on. Called whenever a
    /// device was opened or closed, or events were lost.
    public func seeAnew() {
        seesAllSince = max(seesAllSince, now())
        cancelShortcut()
        cancelTap()
    }
    public private(set) var seesAllSince: UInt64 = 0

    /// The keyboards and mice that are there and cannot be read, by any name.
    /// While there is one, there is no session.
    public func setUnreadable(_ names: Set<String>) -> LinuxInputOutcome {
        guard names != custody.unreadable else { return .running }
        custody.unreadable = names
        tell(.deviceUnreadable, !names.isEmpty)
        seeAnew()
        return !names.isEmpty && (sessionNeedsKeyboard() || custody.hasGrab)
            ? cancel(code: LinuxKeyCustody.notReadable) : .running
    }

    /// The keyboard is gone, or the kernel dropped events of it. What was lost
    /// might have been anything, so nothing may follow from it: output stops,
    /// and listening has to start anew.
    /// - Parameter held: what is down now, nil when the keyboard is gone.
    public func lost(_ device: LinuxDeviceID, held: Set<UInt16>?) -> LinuxInputOutcome {
        if let held, chord.resynchronize(device: device, held: held) { return emergency() }
        return cancel(code: held == nil ? Self.keyboardGone : Self.eventsLost)
    }

    /// A new gesture baseline: nothing that is already held can become a tap.
    public func restartGestures() {
        cancelShortcut()
        session.restartGestures(
            heldKeyIdentities: translator.heldKeyIdentities, heldButtonMask: heldButtons(),
            modifiersNeutral: translator.heldModifiers.isEmpty,
            cutoffNanoseconds: translator.stamp(now()))
        watchPointer(session.pointerWatching)
    }

    // MARK: Events

    /// Core is about to open a session, and then asks where the cursor is.
    /// The keyboards are taken first, so what is typed while that answer is on
    /// its way does not go to another program. False: there can be no session,
    /// and this tap opens none later either.
    public func prepareSession() -> Bool {
        guard !isPrepared else { return custody.ownsEveryKeyboard }
        let taking = custody.take()
        if case .impossible(let code) = taking, ![LinuxKeyCustody.notOwned, LinuxKeyCustody.notReadable].contains(code) {
            takeFailure = code
        }
        if taking != .notNow { tell(.keyboardShared, taking == .impossible(code: LinuxKeyCustody.notOwned)) }
        guard taking == .taken else { return false }
        isPrepared = true
        tookAfter = now() - eventTime
        return true
    }

    public func handle(_ event: LinuxKeyEvent, shortcutEligible: Bool = true) -> LinuxInputOutcome {
        let (code, device) = (event.code, event.device)
        if event.value != 2,
           chord.observe(code, isDown: event.value == 1, device: device) {
            return emergency()
        }
        guard !custody.wasForceReleased else { return .running }
        (eventTime, tookAfter) = (event.timeNanoseconds, nil)
        isPrepared = sessionNeedsKeyboard()
        if event.value != 0 || isPrepared || !shortcutEligible { cancelShortcut() }
        if custody.isExcluded(device) { return handleExcluded(event) }
        switch event.value {
        case 0:
            // The desktop gets the release before Core acts on it, so a click
            // that follows never finds the key still down.
            guard custody.released(code, on: device) else { return cancel(code: 0) }
            guard let release = translator.release(code, device: device, at: eventTime) else { break }
            guard route(release) != nil else { return cancel(code: 0) }
            if let pendingShortcut, translator.heldModifiers.isEmpty, translator.heldKeyIdentities.isEmpty {
                cancelShortcut()
                if eventTime > pendingShortcut.pressed,
                   eventTime - pendingShortcut.pressed <= IdleInputPolicy.defaultProvisionalSessionLifetimeNanoseconds,
                   let evidence = session.releasedShortcutEvidence() {
                    pendingShortcut.binding(evidence.0, evidence.1)
                }
            }
        case 1:
            // The device is a mouse too, which only the next run knows.
            if LinuxKeyTable.isButton(code) { return cancel(code: Self.keyboardIsAMouse) }
            guard let consumed = route(translator.press(code, device: device, at: eventTime),
                                       shortcutEligible: shortcutEligible),
                  custody.pressed(code, on: device, consumed: consumed)
            else { return cancel(code: 0) }
        default:
            // Core sees repeats of what it saw pressed. The desktop makes its own.
            guard route(translator.repeated(code, device: device, at: eventTime)) != nil else { return cancel(code: 0) }
        }
        return reconcile()
    }

    /// A keyboard that is a mouse as well. It starts no tap, and what is
    /// pressed on it belongs to the desktop. A key on it ends a session, for
    /// Arpino is not the only one to get it.
    private func handleExcluded(_ event: LinuxKeyEvent) -> LinuxInputOutcome {
        handlePointer(.scroll, at: event.timeNanoseconds)
        if event.value == 1, !LinuxKeyTable.isButton(event.code), sessionNeedsKeyboard() { return endSession() }
        return reconcile()
    }

    public func handlePointer(_ kind: WindowsPointerObservation.Kind, at time: UInt64) {
        guard !custody.wasForceReleased else { return }
        cancelShortcut()
        // The device table excludes our own pointer. As on the Mac, a
        // physical press hands typing back to the newly clicked app. Core
        // keeps ownership of an actual drag until it can release safely.
        if sessionNeedsKeyboard() {
            switch kind {
            case .button(_, true): closeSession()
            case .scroll: interruptOnScroll()
            case .button(_, false): break
            }
        }
        if let watch = session.observePointer(
            WindowsPointerObservation(kind: kind), timestampNanoseconds: translator.stamp(time)) {
            watchPointer(watch)
        }
    }

    /// A discarded button-down would leave the next application with a
    /// grid that no longer belongs to it. Retire any uncommitted target.
    func pointerEventsLost() {
        if !custody.wasForceReleased, sessionNeedsKeyboard() { closeSession() }
    }

    /// Ends a session that has not every keyboard, and gives the keyboards back
    /// after one. Also called when something other than a key may have ended it.
    public func reconcile() -> LinuxInputOutcome {
        guard !custody.wasForceReleased else { return .running }
        if let failure = takeFailure {
            takeFailure = nil
            return cancel(code: failure)
        }
        isPrepared = sessionNeedsKeyboard()
        if isPrepared { return custody.ownsEveryKeyboard ? .running : endSession() }
        return custody.giveBack().map { cancel(code: $0) } ?? .running
    }

    /// If Core will not close it, listening ends.
    private func endSession() -> LinuxInputOutcome {
        closeSession()
        guard !sessionNeedsKeyboard() else { return cancel(code: LinuxKeyCustody.notOwned) }
        return custody.giveBack().map { cancel(code: $0) } ?? .running
    }

    // MARK: Ending

    /// The input stream ended on its own; Core closes any session it had.
    public func streamWasLost() { _ = cancel(code: 0) }

    /// The app stops listening.
    public func stop(
        disconnectingRuntime: Bool, emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?
    ) {
        revokeOutput()
        custody.forceRelease()
        session.stop(
            disconnectingRuntime: disconnectingRuntime,
            emergencyReleaseCommand: emergencyReleaseCommand)
        watchPointer(false)
    }

    public static var keyboardGone: Int32 { -10 }
    public static var keyboardIsAMouse: Int32 { -11 }
    public static var eventsLost: Int32 { -12 }
    public static var keyboardAppeared: Int32 { -13 }

    // MARK: Private

    private func emergency() -> LinuxInputOutcome {
        revokeOutput()
        custody.forceRelease()
        return .emergency
    }

    /// Output first, then the keyboards, then Core, which ends its session
    /// without having been told of any release.
    private func cancel(code: Int32) -> LinuxInputOutcome {
        revokeOutput()
        custody.forceRelease()
        session.hookWasLost()
        watchPointer(false)
        return .failed(code: code)
    }

    /// Whether Core used the key, or nil when a key Arpino sends itself failed.
    private func route(_ translation: WindowsKeyTranslation, shortcutEligible: Bool = false) -> Bool? {
        let observe = observesShortcutKey(translation, eligible: shortcutEligible)
        let verdict = session.process(translation, observeKeyOnly: observe)
        if let watch = verdict.watchPointer { watchPointer(watch) }
        if verdict.instructions.contains(.suppressMenuActivation), !custody.markModifierUsed() { return nil }
        return verdict.routing == .consume
    }

    /// Idle shortcuts already reached the foreground application. Keep both
    /// edges with it, then take the keyboards once, at the final release. Any
    /// intervening press, repeat, mouse input, late edge or device change
    /// cancels the attempt. Right Alt belongs to AltGr combinations.
    private func observesShortcutKey(_ translation: WindowsKeyTranslation, eligible: Bool) -> Bool {
        guard case .key(let event, let identity) = translation else { return false }
        if event.phase == .up { return shortcutKeys.remove(identity) != nil }
        if shortcutKeys.contains(identity) { return true }
        guard !event.isRepeat else { return false }
        // KDE uses Alt+Tab where the Mac uses Command+Tab. A selected
        // control must not survive the switch, even if focus notifications
        // arrive after the next keystroke. Keep both edges with KDE. Core
        // retains an actual drag until it can release it safely.
        if isPrepared, event.physicalKey == "Tab",
           event.modifiers == [.alt] || event.modifiers == [.alt, .shift] {
            closeSession()
            shortcutKeys.insert(identity)
            return true
        }
        guard event.modifiers.count >= 2 || (183...190).contains(identity) else { return false }
        let chord = InputChord(physicalKey: event.physicalKey, modifiers: event.modifiers)
        if pauseRoute?.passes(chord) == true, !translator.heldModifiers.contains(.rightAlt) {
            shortcutKeys.insert(identity)
            return true
        }
        guard !isPrepared else { return false }
        let binding: LinuxOpeningAction
        if let action = session.opening(chord) {
            binding = action
        } else if let openings, let shortcut = openings.openingShortcut(chord) {
            binding = { openings.handleReleasedShortcut(shortcut, release: $0, pointerLocation: $1) }
        } else { return false }
        shortcutKeys.insert(identity)
        if eligible, !custody.hasGrab, !translator.heldModifiers.contains(.rightAlt),
           translator.heldModifiers.count == event.modifiers.count, translator.heldKeyIdentities == [identity],
           session.shortcutButtonsAreUp {
            pendingShortcut = (binding, eventTime)
        }
        return true
    }

    func cancelShortcut() { pendingShortcut = nil }

    /// The tap in progress will not open the grid: something that would have
    /// cancelled it may have gone unseen. A missed tap is fine.
    public func cancelTap() {
        guard session.pointerWatching else { return }
        if let watch = session.pointerWatchUnavailable() { watchPointer(watch) }
    }
}
