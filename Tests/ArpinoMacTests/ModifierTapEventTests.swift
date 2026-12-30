import Carbon.HIToolbox
@preconcurrency import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// One tap, or two, on a right modifier key opens a mode if nothing else happens meanwhile. Here the events of macOS
// come in as they do in the app. The rules of a tap have their own tests in the core: `ModifierTapRecognizerTests`.

@Test("One tap or two taps open the grid with the last release, and the next key is the grid's, however fast it is",
      arguments: ModifierActivationGesture.all)
func tapsOpenTheGrid(gesture: ModifierActivationGesture) {
    let listener = KeyboardListener(gesture)
    listener.mac.pointer.value = DesktopPoint(x: -700, y: 100)
    listener.performGesture()
    listener.expectOpenedOnce()
    #expect(listener.presenter.currentFrame?.content == .grid(.fullGrid))
    #expect(listener.presenter.currentFrame?.geometry.display.id == 2)
    listener.expectTaken(.key(kVK_ANSI_A), after: 0)
    listener.expectTaken(.key(kVK_ANSI_A, isDown: false), after: 1)
    #expect(listener.presenter.currentFrame?.stage == .rowSelected)
}

@Test("A tap that opens Quick Mode or Free Mode works the same way", arguments: [SessionMode.quick, .free])
func tapsOpenOtherModes(mode: SessionMode) throws {
    let listener = KeyboardListener(.twoOptionTaps, opens: mode)
    listener.performGesture()
    if mode == .quick {
        listener.expectTaken(.key(kVK_ANSI_A), after: 0)
        try listener.windows.latest().find()
    }
    listener.expectOpenedOnce()
    let frame = listener.presenter.currentFrame
    #expect((frame?.quickMode != nil) == (mode == .quick) && (frame?.freeMode != nil) == (mode == .free))
}

/// What can happen while the person taps.
enum DuringATap: CaseIterable, Sendable {
    case key, button, leftCommand, arpinosOwnClick
    case scroll(ScrollKind)

    static let allCases: [DuringATap] = [.key, .button, .leftCommand, .arpinosOwnClick]
        + ScrollKind.allCases.map(DuringATap.scroll)

    /// The person does nothing here.
    var isHarmless: Bool {
        switch self {
        case .arpinosOwnClick: true
        case .scroll(let scroll): !scroll.isNewInput
        default: false
        }
    }

    var events: [CGEvent] {
        switch self {
        case .key: [Held.key.press, Held.key.release]
        case .button: [Held.button.press, Held.button.release]
        case .leftCommand: [.modifier(kVK_Command, flags: .leftCommand), .modifier(kVK_Command, flags: [])]
        case .arpinosOwnClick: [Held.button.press.fromArpino(), Held.button.release.fromArpino()]
        case .scroll(let scroll): [.scroll(scroll)]
        }
    }
}

@Test("Whatever else the person does during a tap, or between two, it does not count",
      arguments: ModifierActivationGesture.all, DuringATap.allCases)
func disturbedTap(gesture: ModifierActivationGesture, other: DuringATap) {
    // The place is after so many presses and releases.
    for place in 1..<2 * gesture.tapCount {
        let listener = KeyboardListener(gesture, label: "after \(place)")
        for number in 0..<2 * gesture.tapCount {
            if number == place { for event in other.events { listener.expectPassed(event) } }
            if number.isMultiple(of: 2) { listener.press() } else { listener.release() }
        }
        if other.isHarmless { listener.expectOpenedOnce() } else { listener.expectRefused() }
    }
}

@Test("While a key or a button is held, a tap opens nothing. Its release settles that, also one that nobody has seen",
      arguments: Held.allCases, [false, true])
func heldDuringATap(held: Held, releaseIsHidden: Bool) {
    let listener = KeyboardListener(.oneCommandTap)
    // macOS knows it before Arpino gets the press.
    listener.mac.heldInput.value = [held.input]
    listener.expectPassed(held.press)
    listener.performGesture()
    listener.expectClosed()
    // macOS shows no events while a password is typed.
    if !releaseIsHidden { listener.expectPassed(held.release) }
    listener.mac.heldInput.value = []
    listener.performGesture()
    listener.expectOpenedOnce()
}

@Test("A key that is held for longer than a tap opens nothing")
func longPress() {
    let listener = KeyboardListener(.oneCommandTap)
    listener.press()
    listener.expectPassed(listener.openingKey(isDown: false), after: 351)
    listener.expectRefused()
}

@Test("While a password field has the keyboard, a tap opens nothing. The first tap after that counts")
func tapAndPassword() {
    let listener = KeyboardListener(.oneCommandTap)
    listener.mac.secureTypingIsOn.value = true
    listener.performGesture()
    listener.expectClosed()
    listener.mac.secureTypingIsOn.value = false
    listener.performGesture()
    listener.expectOpenedOnce()
}

@Test("Scrolling does not take back a mode that is about to open")
func scrollBeforeTheWindowIsFound() throws {
    let listener = KeyboardListener(.oneOptionTap, opens: .quick)
    listener.performGesture()
    listener.expectPassed(.scroll(.fingers))
    try listener.windows.latest().find()
    listener.expectOpenedOnce()
}
