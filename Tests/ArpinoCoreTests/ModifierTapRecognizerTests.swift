import Testing
@testable import ArpinoCore

/// The person taps a modifier key: down and up again, and nothing else happens meanwhile.
@Suite("Recognizing taps on a modifier key")
struct ModifierTapRecognizerTests {
    @Test("A tap is complete when its key comes up. The second of two taps is a double tap, and the third is single",
          arguments: ActivationGestureModifier.allCases)
    func taps(modifier: ActivationGestureModifier) {
        var keyboard = Keyboard()
        for tap in [.singleTap, .doubleTap, .singleTap, .doubleTap] as [ActivationGestureTap] {
            #expect(keyboard.press(modifier) == nil)
            #expect(keyboard.release(modifier) == ModifierActivationGesture(modifier: modifier, tap: tap))
        }
    }

    @Test("A tap lasts 350 ms at most, and the second one begins 400 ms after the first at the latest", arguments: [
        (350, 400, [.singleTap, .doubleTap]), (350, 401, [.singleTap, .singleTap]), (351, 400, []),
    ] as [(UInt64, UInt64, [ActivationGestureTap])])
    func times(length: UInt64, pause: UInt64, taps: [ActivationGestureTap]) {
        var keyboard = Keyboard(), found: [ActivationGestureTap] = []
        for _ in 0..<2 {
            keyboard.press(after: pause)
            if let tap = keyboard.release(after: length) { found.append(tap.tap) }
        }
        #expect(found == taps)
    }

    @Test("A time that lies before the last one completes nothing")
    func timesOutOfOrder() {
        var recognizer = ModifierTapRecognizer()
        let press = ModifierTapEvent.modifier(.rightCommand, isDown: true, alone: true)
        let release = ModifierTapEvent.modifier(.rightCommand, isDown: false, alone: true)
        #expect(recognizer.observe(press, at: 100, isDown: { _ in false }) == nil)
        #expect(recognizer.observe(release, at: 99, isDown: { _ in false }) == nil)
    }

    // MARK: Something else happens

    static let otherEvents: [ModifierTapEvent] = [
        .other, .ordinary(.key(46), isDown: false), .ordinary(.button(0), isDown: false),
        .modifier(.rightOption, isDown: false, alone: true),
    ]

    @Test("Whatever happens while the key is down, it was no tap. The next one counts", arguments: otherEvents)
    func duringATap(event: ModifierTapEvent) {
        var keyboard = Keyboard()
        keyboard.press()
        keyboard.send(event)
        #expect(keyboard.release() == nil)
        #expect(keyboard.tap() == .oneCommandTap)
    }

    @Test("Whatever happens between two taps, they are no double tap", arguments: otherEvents)
    func betweenTwoTaps(event: ModifierTapEvent) {
        var keyboard = Keyboard()
        #expect(keyboard.tap() == .oneCommandTap)
        keyboard.send(event)
        #expect(keyboard.tap() == .oneCommandTap)
        #expect(keyboard.tap() == .twoCommandTaps)
    }

    @Test("Taps on two keys are no double tap")
    func twoKeys() {
        var keyboard = Keyboard()
        #expect(keyboard.tap(.rightCommand) == .oneCommandTap)
        #expect(keyboard.tap(.rightOption) == .oneOptionTap)
        #expect(keyboard.tap(.rightCommand) == .oneCommandTap)
    }

    @Test("A key that goes down or comes up together with another modifier key is not tapped", arguments: [
        (true, false), (false, true), (false, false),
    ])
    func notAlone(atThePress: Bool, atTheRelease: Bool) {
        var keyboard = Keyboard()
        keyboard.send(.modifier(.rightCommand, isDown: true, alone: atThePress))
        #expect(keyboard.send(.modifier(.rightCommand, isDown: false, alone: atTheRelease)) == nil)
        #expect(keyboard.tap() == .oneCommandTap)
    }

    // MARK: Something is held

    @Test("While a key or a button is held, no tap counts. Once it is up, the next one does", arguments: [
        OrdinaryInput.key(46), .button(0),
    ])
    func held(input: OrdinaryInput) {
        var keyboard = Keyboard()
        keyboard.hold(input)
        #expect(keyboard.tap() == nil && keyboard.tap() == nil)
        keyboard.press()
        keyboard.letGo(input)
        #expect(keyboard.release() == nil, "it was still down when the tap began")
        #expect(keyboard.tap() == .oneCommandTap)
    }

    /// macOS hides releases from Arpino while a password is typed.
    @Test("If the release of a held key was hidden, the next tap counts")
    func hiddenRelease() {
        var keyboard = Keyboard()
        keyboard.hold(.key(46))
        keyboard.hold(.button(0))
        #expect(keyboard.tap() == nil)
        keyboard.held = [.button(0)]
        #expect(keyboard.tap() == nil)
        keyboard.held = []
        #expect(keyboard.tap() == .oneCommandTap)
    }

    /// The last repeat of a key can arrive when the key is up already.
    @Test("What macOS has shown as down once can be read from then on")
    func lateRepeat() {
        var keyboard = Keyboard()
        keyboard.hold(.key(46))
        keyboard.held = []
        keyboard.send(.ordinary(.key(46), isDown: true))
        #expect(keyboard.tap() == .oneCommandTap)
    }

    /// Another program has sent this key, or has made it from another one. It can end before it sends the release.
    @Test("A held key that macOS does not show counts as long as it can still repeat")
    func keyThatMacOSDoesNotShow() {
        let key = ModifierTapEvent.ordinary(.key(0), isDown: true)
        var keyboard = Keyboard()
        keyboard.send(key)
        #expect(keyboard.tap() == nil)
        keyboard.send(key, after: 1_900)
        #expect(keyboard.tap() == nil)
        keyboard.send(.ordinary(.key(0), isDown: false))
        #expect(keyboard.tap() == .oneCommandTap)

        keyboard.send(key)
        keyboard.press(after: 2_000)
        #expect(keyboard.release() == nil)
        keyboard.send(key)
        keyboard.press(after: 2_001)
        #expect(keyboard.release() == .oneCommandTap)
    }

    /// A mouse tool has sent it. If that ends before it sends the release, the shortcuts must work again by themselves.
    @Test("A mouse button that macOS does not show counts until its release, but no longer than 10 seconds")
    func buttonThatMacOSDoesNotShow() {
        let press = ModifierTapEvent.ordinary(.button(3), isDown: true)
        var keyboard = Keyboard()
        keyboard.send(press)
        keyboard.press(after: 10_000)
        #expect(keyboard.holdsMouseButton && keyboard.release() == nil)
        keyboard.send(.ordinary(.button(3), isDown: false))
        #expect(!keyboard.holdsMouseButton && keyboard.tap() == .oneCommandTap)

        keyboard.send(press)
        keyboard.press(after: 10_001)
        #expect(!keyboard.holdsMouseButton && keyboard.release() == .oneCommandTap)
    }

    @Test("The recognizer knows whether a mouse button is held, also if its release was hidden")
    func mouseButton() {
        var keyboard = Keyboard()
        keyboard.hold(.key(46))
        #expect(!keyboard.holdsMouseButton)
        keyboard.hold(.button(2))
        #expect(keyboard.holdsMouseButton)
        keyboard.held = [.key(46)]
        #expect(!keyboard.holdsMouseButton)
    }

    @Test("If a release of the modifier key was hidden, the next press begins a new tap. A release alone is no tap")
    func hiddenReleaseOfTheModifier() {
        var keyboard = Keyboard()
        #expect(keyboard.release() == nil)
        keyboard.press()
        keyboard.press(after: 10_000)
        #expect(keyboard.release() == .oneCommandTap)
    }
}

/// Sends the events to a recognizer, 50 ms apart unless the test says otherwise.
private struct Keyboard {
    private var recognizer = ModifierTapRecognizer()
    private var milliseconds: UInt64 = 0
    /// What macOS says is down.
    var held: Set<OrdinaryInput> = []
    var holdsMouseButton: Bool {
        recognizer.holdsMouseButton(at: milliseconds * 1_000_000, isDown: held.contains)
    }

    @discardableResult
    mutating func send(_ event: ModifierTapEvent, after pause: UInt64 = 50) -> ModifierActivationGesture? {
        milliseconds += pause
        let held = held
        return recognizer.observe(event, at: milliseconds * 1_000_000, isDown: held.contains)
    }

    @discardableResult
    mutating func press(
        _ modifier: ActivationGestureModifier = .rightCommand, after pause: UInt64 = 50
    ) -> ModifierActivationGesture? {
        send(.modifier(modifier, isDown: true, alone: true), after: pause)
    }

    @discardableResult
    mutating func release(
        _ modifier: ActivationGestureModifier = .rightCommand, after pause: UInt64 = 50
    ) -> ModifierActivationGesture? {
        send(.modifier(modifier, isDown: false, alone: true), after: pause)
    }

    mutating func tap(_ modifier: ActivationGestureModifier = .rightCommand) -> ModifierActivationGesture? {
        press(modifier)
        return release(modifier)
    }

    mutating func hold(_ input: OrdinaryInput) {
        held.insert(input)
        send(.ordinary(input, isDown: true))
    }

    mutating func letGo(_ input: OrdinaryInput) {
        held.remove(input)
        send(.ordinary(input, isDown: false))
    }
}
