import Carbon.HIToolbox
@preconcurrency import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// Arpino's keyboard listener without macOS. A test sends the events and decides what macOS answers. The router, the
// runtime and the kernel are the app's own.

// MARK: Events

extension CGEventFlags {
    /// The flags while this key alone is down: the modifier and the bit of its side. The bits are written out here, so
    /// that a slip in the app's table shows.
    static let leftCommand = CGEventFlags(.maskCommand, side: 0x08)
    static let rightCommand = CGEventFlags(.maskCommand, side: 0x10)
    static let leftOption = CGEventFlags(.maskAlternate, side: 0x20)
    static let rightOption = CGEventFlags(.maskAlternate, side: 0x40)
    static let leftControl = CGEventFlags(.maskControl, side: 0x01)
    static let rightControl = CGEventFlags(.maskControl, side: 0x2000)
    static let leftShift = CGEventFlags(.maskShift, side: 0x02)
    static let rightShift = CGEventFlags(.maskShift, side: 0x04)

    private init(_ modifier: CGEventFlags, side: UInt64) {
        self.init(rawValue: modifier.rawValue | side)
    }
}

/// None of these events says what the person at this Mac holds during the run.
extension CGEvent {
    /// The event has its own flags too, as from a keyboard: macOS sets the Fn flag for each arrow key and F-key.
    static func key(_ code: Int, isDown: Bool = true, flags: CGEventFlags = []) -> CGEvent {
        let nothingIsHeld = CGEventSource(stateID: .privateState)
        let event = CGEvent(keyboardEventSource: nothingIsHeld, virtualKey: CGKeyCode(code), keyDown: isDown)!
        event.flags.formUnion(flags)
        return event
    }

    /// A modifier key goes down or up. The flags say what is down after that.
    static func modifier(_ code: Int, flags: CGEventFlags) -> CGEvent {
        let event = key(code)
        event.type = .flagsChanged
        event.flags = flags
        return event
    }

    static func button(_ type: CGEventType) -> CGEvent {
        // Without a marker: a mouse event keeps the first one that it gets.
        let event = CGEvent(mouseEventSource: nil, mouseType: type,
                            mouseCursorPosition: CGPoint(x: 10, y: 10), mouseButton: .left)!
        event.flags = []
        return event
    }

    static func scroll(_ scroll: ScrollKind) -> CGEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                            wheelCount: 1, wheel1: scroll.distance, wheel2: 0, wheel3: 0)!
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: scroll.phases.scroll)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: scroll.phases.momentum)
        event.flags = []
        return event
    }

    /// One event of each kind that the listener gets. While nothing is open, Arpino takes none of them.
    static var ofEveryKind: [CGEvent] {
        [.key(kVK_ANSI_A), .key(kVK_ANSI_A, isDown: false),
         .key(kVK_ANSI_KeypadEnter), .key(kVK_ANSI_KeypadEnter, isDown: false),
         .modifier(kVK_RightCommand, flags: .rightCommand), .modifier(kVK_RightCommand, flags: []),
         .modifier(kVK_RightOption, flags: .rightOption), .modifier(kVK_RightOption, flags: []),
         .modifier(kVK_Command, flags: .leftCommand), .modifier(kVK_Shift, flags: .leftShift),
         .modifier(kVK_RightCommand, flags: .maskCommand),      // without its side
         .button(.leftMouseDown), .button(.leftMouseUp), .button(.rightMouseDown), .button(.rightMouseUp),
         .button(.otherMouseDown), .button(.otherMouseUp)]
            + ScrollKind.allCases.map { .scroll($0) }
    }

    /// The event as Arpino posts it.
    func fromArpino() -> CGEvent {
        setIntegerValueField(.eventSourceUserData, value: Int64(bitPattern: MacEventIdentity.sourceMarker))
        return self
    }

    /// What must be the same after the event has passed through Arpino.
    fileprivate var content: [UInt64] {
        [UInt64(type.rawValue), flags.rawValue, timestamp,
         UInt64(bitPattern: getIntegerValueField(.eventSourceUserData))]
    }
}

/// A kind of scroll event.
enum ScrollKind: String, CaseIterable, Sendable {
    /// The page glides on after a flick on a trackpad or a Magic Mouse. macOS gives these events a momentum phase and
    /// no gesture phase. The person does nothing.
    case coasting
    /// The page stops gliding.
    case coastingEnds
    /// Fingers that move on the trackpad.
    case fingers
    /// Fingers that only rest on the trackpad, for example to stop a gliding page.
    case restingFingers
    /// A mouse wheel, which has no phase at all.
    case wheel
    /// macOS does not send this. It counts as input.
    case bothPhases

    var phases: (scroll: Int64, momentum: Int64) {
        switch self {
        case .coasting: (0, 2)           // kCGMomentumScrollPhaseContinue
        case .coastingEnds: (0, 3)       // kCGMomentumScrollPhaseEnd
        case .fingers: (2, 0)            // kCGScrollPhaseChanged
        case .restingFingers: (128, 0)   // kCGScrollPhaseMayBegin
        case .wheel: (0, 0)
        case .bothPhases: (2, 2)
        }
    }

    /// How far the page moves, in points.
    var distance: Int32 { self == .coastingEnds || self == .restingFingers ? 0 : -5 }
    var isNewInput: Bool { self == .fingers || self == .wheel || self == .bothPhases }
}

// MARK: Gestures

extension ActivationGestureModifier {
    var keyCode: Int {
        switch self {
        case .rightCommand: kVK_RightCommand
        case .rightOption: kVK_RightOption
        case .rightControl: kVK_RightControl
        case .rightShift: kVK_RightShift
        }
    }

    /// The flags while this key alone is down.
    var flags: CGEventFlags {
        switch self {
        case .rightCommand: .rightCommand
        case .rightOption: .rightOption
        case .rightControl: .rightControl
        case .rightShift: .rightShift
        }
    }
}

extension ModifierActivationGesture {
    static let all = ActivationGestureModifier.allCases.flatMap { key in
        ActivationGestureTap.allCases.map { ModifierActivationGesture(modifier: key, tap: $0) }
    }

    var tapCount: Int { tap == .doubleTap ? 2 : 1 }
}

// MARK: macOS

/// What macOS answers while Arpino listens.
final class FakeMac: Sendable {
    /// The clock of the runtime and the kernel. The times of the events are on another clock.
    let clock = Locked<UInt64>(10_000_000_000)
    let pointer = Locked(DesktopPoint(x: 100, y: 100))
    /// What macOS says when Arpino asks whether a key or a button is really held.
    let heldInput = Locked<Set<OrdinaryInput>>([])
    let secureTypingIsOn = Locked(false)
}

/// Something that the person can hold while they tap a modifier key.
enum Held: CaseIterable, Sendable {
    case key
    case button

    var input: OrdinaryInput { keyCode.map { .key($0) } ?? .button(0) }
    var press: CGEvent { event(isDown: true) }
    var release: CGEvent { event(isDown: false) }

    private var keyCode: UInt16? {
        switch self {
        case .key: UInt16(kVK_ANSI_A)
        case .button: nil
        }
    }

    private func event(isDown: Bool) -> CGEvent {
        keyCode.map { .key(Int($0), isDown: isDown) } ?? .button(isDown ? .leftMouseDown : .leftMouseUp)
    }
}

// MARK: The listener

/// Where each event comes in, with everything behind it. There is no event tap and no thread: the test sends the
/// events.
final class KeyboardListener: @unchecked Sendable {
    let mac = FakeMac()
    let runtime: AppRuntime
    let presenter = RecordingOverlayPresenter()
    let pageMotion: PageMotion
    /// Quick Mode opens only when a search for the front window has ended.
    let windows = ManualWindowSearches(at: AnswerDesk())
    let controls = ManualControlSearches(at: AnswerDesk())
    /// How often the shortcut for Pause came, ⌃⌥⌘P.
    let pauses = Locked(0)

    /// What the listener does when macOS has switched it off.
    enum End: Sendable { case reportsTheFailure, stopsItsRunLoop }
    let ends = Locked<[End]>([])

    private let router: MacActivationTapEventRouter
    private let gesture: ModifierActivationGesture
    private let label: String
    private var timeOfLastEvent: UInt64 = 0

    /// `gesture` opens `mode`. Without a gesture, ⇧⌘Space opens the grid. The label names the case of a loop in a
    /// failure.
    init(_ gesture: ModifierActivationGesture? = nil, opens mode: SessionMode = .grid, label: String = "") {
        self.gesture = gesture ?? .oneCommandTap
        self.label = label
        let mac = mac
        let kernel = SafetyKernel.withoutOutput(now: { mac.clock.value })
        kernel.setProtectedInputProbe { mac.secureTypingIsOn.value }
        runtime = AppRuntime(
            safetyKernel: kernel, overlayPresenter: presenter, quickModeProvider: controls,
            frontWindowProvider: windows, pointerLocation: { mac.pointer.value },
            timers: RuntimeTimers(nudge: ManualTimers(), limits: ManualTimers()),
            nowNanoseconds: { mac.clock.value })
        var settings = RuntimeSettings.testing
        if let gesture {
            settings = switch mode {
            case .grid: settings.withTaps(grid: gesture)
            case .quick: settings.withTaps(quick: gesture)
            case .free: settings.withTaps(free: gesture)
            }
        }
        runtime.start(environment: .ready.with(\.displaySnapshot, twoDisplaySnapshot).with(\.settings, settings))
        pageMotion = PageMotion(now: { mac.clock.value })
        router = MacActivationTapEventRouter(
            runtime: runtime, pageMotion: pageMotion,
            takesForPause: { [pauses] in
                guard $0 == KeyChord(physicalKey: "P", modifiers: [.control, .option, .command]) else { return false }
                pauses.increment()
                return true
            },
            reportTapFailure: { [ends] in ends.append(.reportsTheFailure) },
            isDown: { mac.heldInput.value.contains($0) },
            stopCurrentRunLoop: { [ends] in ends.append(.stopsItsRunLoop) })
    }

    deinit { runtime.setPaused(true) }

    // MARK: Events

    /// Sends one event, and returns what the app in front gets.
    func route(_ event: CGEvent, after milliseconds: UInt64 = 10) -> CGEvent? {
        timeOfLastEvent += milliseconds * 1_000_000
        event.timestamp = timeOfLastEvent
        return router.route(type: event.type, event: event)
    }

    /// The app in front must get this event, unchanged.
    func expectPassed(
        _ event: CGEvent, after milliseconds: UInt64 = 10, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        event.timestamp = timeOfLastEvent + milliseconds * 1_000_000
        let content = event.content
        check(route(event, after: milliseconds) === event, "the app did not get the event", sourceLocation)
        check(event.content == content, "the event changed", sourceLocation)
    }

    /// Arpino must take this event, so that the app in front does not get it.
    func expectTaken(
        _ event: CGEvent, after milliseconds: UInt64 = 10, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        check(route(event, after: milliseconds) == nil, "the app got the event", sourceLocation)
    }

    /// macOS switches the listener off. It says so in the type that it gives with some event. Returns what the app in
    /// front gets.
    func disable(by type: CGEventType, with event: CGEvent) -> CGEvent? {
        router.route(type: type, event: event)
    }

    // MARK: The key that opens a mode

    func openingKey(isDown: Bool) -> CGEvent {
        .modifier(gesture.modifier.keyCode, flags: isDown ? gesture.modifier.flags : [])
    }

    func press(sourceLocation: SourceLocation = #_sourceLocation) {
        expectPassed(openingKey(isDown: true), sourceLocation: sourceLocation)
    }

    func release(sourceLocation: SourceLocation = #_sourceLocation) {
        expectPassed(openingKey(isDown: false), sourceLocation: sourceLocation)
    }

    /// All taps of the gesture. Nothing may open before the last release.
    func performGesture(sourceLocation: SourceLocation = #_sourceLocation) {
        for _ in 0..<gesture.tapCount {
            press(sourceLocation: sourceLocation)
            expectClosed(sourceLocation: sourceLocation)
            release(sourceLocation: sourceLocation)
        }
    }

    // MARK: What the person sees

    /// Nothing is open, and Arpino is ready.
    func expectClosed(sourceLocation: SourceLocation = #_sourceLocation) {
        let phase = runtime.snapshot.phase
        check(presenter.currentFrame == nil && phase == .ready, "something is open, phase \(phase)", sourceLocation)
    }

    /// A mode is open, and nothing else has opened.
    func expectOpenedOnce(sourceLocation: SourceLocation = #_sourceLocation) {
        let phase = runtime.snapshot.phase, count = presenter.frames.count
        check(presenter.currentFrame != nil && phase == .modeOpen && count == 1,
              "\(count) frames were shown, phase \(phase)", sourceLocation)
    }

    /// The gesture did not count: nothing has opened, typing goes to the app, and the next gesture opens as usual.
    func expectRefused(sourceLocation: SourceLocation = #_sourceLocation) {
        expectClosed(sourceLocation: sourceLocation)
        expectPassed(.key(kVK_ANSI_D), sourceLocation: sourceLocation)
        expectPassed(.key(kVK_ANSI_D, isDown: false), sourceLocation: sourceLocation)
        check(presenter.frames.isEmpty, "something had opened", sourceLocation)
        performGesture(sourceLocation: sourceLocation)
        expectOpenedOnce(sourceLocation: sourceLocation)
    }

    private func check(_ condition: Bool, _ failure: String, _ sourceLocation: SourceLocation) {
        #expect(condition, "\(failure)\(label.isEmpty ? "" : " (\(label))")", sourceLocation: sourceLocation)
    }
}
