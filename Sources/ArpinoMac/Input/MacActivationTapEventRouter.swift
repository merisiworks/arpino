import CoreFoundation
import CoreGraphics
import ArpinoCore

/// Decides about each event of the keyboard listener: Arpino takes it, or the app in front gets it, always unchanged.
/// Only a key can be taken. A tap on a modifier key can open a mode, but the app in front gets that key too.
///
/// Each run of the listener has a router of its own, which stays on the thread of that run.
final class MacActivationTapEventRouter {
    private let runtime: AppRuntime
    private let pageMotion: PageMotion
    private let takesForPause: (KeyChord) -> Bool
    private let reportTapFailure: () -> Void
    private let isDown: (OrdinaryInput) -> Bool
    private let stopCurrentRunLoop: () -> Void
    private var taps = ModifierTapRecognizer()
    /// The key of the shortcut for Pause, from its press to its release.
    private var pauseKey: String?

    static let pointerInterferenceTypes: [CGEventType] = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp, .scrollWheel,
    ]

    /// The kinds of events that the listener asks macOS for.
    static let eventMask = ([.keyDown, .keyUp, .flagsChanged] + pointerInterferenceTypes)
        .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }

    /// - Parameter takesForPause: Whether this press is the shortcut for Pause. If it is, everything has stopped when
    ///   this returns.
    init(
        runtime: AppRuntime,
        pageMotion: PageMotion = PageMotion(),
        takesForPause: @escaping (KeyChord) -> Bool = { _ in false },
        reportTapFailure: @escaping () -> Void,
        isDown: @escaping (OrdinaryInput) -> Bool = MacInputEventAdapter.isDown,
        stopCurrentRunLoop: @escaping () -> Void = { CFRunLoopStop(CFRunLoopGetCurrent()) }
    ) {
        self.runtime = runtime
        self.pageMotion = pageMotion
        self.takesForPause = takesForPause
        self.reportTapFailure = reportTapFailure
        self.isDown = isDown
        self.stopCurrentRunLoop = stopCurrentRunLoop
    }

    /// Returns what the app in front gets: the event itself, or nil.
    func route(type: CGEventType, event: CGEvent) -> CGEvent? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS has switched the listener off. From here until the next run nobody sees whether a page scrolls.
            pageMotion.noteMove()
            reportTapFailure()
            stopCurrentRunLoop()
            return event
        }
        guard type == event.type else { return event }
        switch type {
        case .keyDown, .keyUp:
            observeTap(event)
            return routeKey(event)
        case .flagsChanged:
            observeTap(event)
        case _ where Self.pointerInterferenceTypes.contains(type):
            observePointer(event)
        default: break
        }
        return event
    }

    private func routeKey(_ event: CGEvent) -> CGEvent? {
        let isBesideMouseButton = taps.holdsMouseButton(at: UInt64(event.timestamp), isDown: isDown)
        guard let key = MacInputEventAdapter.normalized(
            from: event, isBesideMouseButton: isBesideMouseButton, isDown: isDown) else { return event }
        if isForPause(key) { return nil }
        guard runtime.handleKey(key) == .passThrough else { return nil }
        if !key.isForMacOS { appGetsKey(event) }
        return event
    }

    /// The shortcut for Pause works in every state, so neither the runtime nor another app has a say in it.
    private func isForPause(_ key: KeyEvent) -> Bool {
        if key.isFreshPress, takesForPause(key.chord) {
            pauseKey = key.physicalKey
            return true
        }
        guard key.physicalKey == pauseKey else { return false }
        // A new press without the modifiers is for others. The release before it was lost.
        if key.isFreshPress || key.phase == .up { pauseKey = nil }
        return !key.isFreshPress
    }

    /// The app in front can move its page with this key.
    private func appGetsKey(_ event: CGEvent) {
        // macOS sets Fn for the arrow keys, the page keys and the function keys too.
        let writes = event.flags.isDisjoint(with: [.maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn])
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if pageMotion.noteKey(code, isDown: event.type == .keyDown, writes: writes) { runtime.pageMayMove() }
    }

    private func observePointer(_ event: CGEvent) {
        if event.type == .scrollWheel {
            guard observeScroll(event) else { return }
        } else if !event.isFromArpino, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            // A click in an app gives typing back to it.
            runtime.mouseButtonPressed()
        }
        observeTap(event)
    }

    /// True if the person scrolls. That is input, so it ends a tap.
    private func observeScroll(_ event: CGEvent) -> Bool {
        // A page glides on after a flick on a trackpad or a Magic Mouse. These events have a momentum phase and no
        // phase of a gesture. A mouse wheel has neither, and fingers on the trackpad have the phase of a gesture.
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        let isGliding = momentum != 0 && event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0
        let glideEnds = isGliding && momentum == Int64(CGMomentumScrollPhase.end.rawValue)
        // Two fingers that only rest on the trackpad send events too.
        guard event.scrolls || glideEnds else { return false }
        pageMotion.noteMove()
        if isGliding {
            // The labels of a page that has glided for longer than Quick Mode waits are right only now.
            if glideEnds { runtime.pageMayMove() }
            return false
        }
        if !event.isFromArpino { runtime.pageScrolled() }
        return true
    }

    /// A tap on a modifier key is complete with the release of that key. A click that Arpino makes meanwhile is no
    /// input of the person.
    private func observeTap(_ event: CGEvent) {
        guard !event.isFromArpino, let tap = taps.observe(
            MacInputEventAdapter.tapEvent(from: event), at: UInt64(event.timestamp), isDown: isDown) else { return }
        runtime.handleTap(tap)
    }
}

private extension CGEvent {
    /// Whether a scroll event has a distance. Fingers that move slowly send steps of less than a line.
    var scrolls: Bool {
        [.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventDeltaAxis1,
         .scrollWheelEventDeltaAxis2].contains { getIntegerValueField($0) != 0 }
    }
}
