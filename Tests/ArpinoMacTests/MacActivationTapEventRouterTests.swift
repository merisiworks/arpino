import Carbon.HIToolbox
@preconcurrency import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// Arpino takes a key only while something of it is open, or when the key opens something. The app in front gets every
// other event, unchanged.

private extension CGEvent {
    /// The press of ⌘⇧Space, which opens the grid.
    static var gridShortcut: CGEvent { .key(kVK_Space, flags: [.maskCommand, .maskShift]) }
    /// The press of ⌃⌥⌘P.
    static var pauseShortcut: CGEvent {
        .key(kVK_ANSI_P, flags: [.maskControl, .maskAlternate, .maskCommand])
    }

    /// macOS sends this while the key stays down.
    var repeated: CGEvent {
        setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        return self
    }
}

private extension KeyboardListener {
    func openGrid() {
        expectTaken(.gridShortcut)
        expectOpenedOnce()
    }

    func turnOnPointerActions() throws {
        let environment = try #require(runtime.environment)
        runtime.replaceEnvironment(environment.with(\.capability.clicksAreOn, true))
    }

    /// Presses and releases keys that are for the open mode.
    func type(_ keys: Int...) {
        for key in keys {
            for isDown in [true, false] { expectTaken(.key(key, isDown: isDown)) }
        }
    }
}

@Test("While nothing is open, the app gets every event")
func eventsWhileNothingIsOpen() {
    let listener = KeyboardListener()
    for event in CGEvent.ofEveryKind { listener.expectPassed(event) }
    listener.expectClosed()
}

@Test("What Arpino posts itself is no input of the person, so it opens nothing",
      arguments: ModifierActivationGesture.all)
func eventsFromArpino(gesture: ModifierActivationGesture) {
    let listener = KeyboardListener(gesture)
    for event in CGEvent.ofEveryKind { listener.expectPassed(event.fromArpino()) }
    for isDown in [true, false, true, false] {
        listener.expectPassed(listener.openingKey(isDown: isDown).fromArpino())
    }
    listener.expectRefused()
}

/// A click of Arpino would get in the way of what the person does with the mouse.
@Test("While the person holds a mouse button, no shortcut opens a mode, and the app gets the key")
func shortcutBesideAMouseButton() {
    let listener = KeyboardListener()
    listener.mac.heldInput.value = [.button(0)]
    listener.expectPassed(.button(.leftMouseDown))
    for isDown in [true, false] {
        listener.expectPassed(.key(kVK_Space, isDown: isDown, flags: [.maskCommand, .maskShift]))
    }
    listener.expectClosed()
    listener.mac.heldInput.value = []
    listener.expectPassed(.button(.leftMouseUp))
    listener.openGrid()
}

/// A program can press a button and end before it releases it. The shortcuts must not stay dead for that.
@Test("A mouse button that macOS does not show as held counts for ten seconds")
func buttonWithoutARelease() {
    for (milliseconds, stillCounts) in [(10_000, true), (10_001, false)] as [(UInt64, Bool)] {
        let listener = KeyboardListener(label: "after \(milliseconds) ms")
        listener.expectPassed(.button(.leftMouseDown))
        if stillCounts {
            listener.expectPassed(.gridShortcut, after: milliseconds)
            listener.expectClosed()
        } else {
            listener.expectTaken(.gridShortcut, after: milliseconds)
            listener.expectOpenedOnce()
        }
    }
}

@Test("The open grid takes the press and the release of each of its keys")
func keysOfTheGrid() throws {
    for name in GridKeyMatrix.defaults.keys {
        let key = Int(try #require(codeOfKey(name)))
        let listener = KeyboardListener(label: name)
        listener.openGrid()
        listener.expectTaken(.key(key))
        #expect(listener.presenter.currentFrame?.stage == .rowSelected, "\(name)")
        listener.expectTaken(.key(key, isDown: false))
    }
}

private func codeOfKey(_ name: String) -> CGKeyCode? { MacInputEventAdapter.keyCodes[name] }

@Test("The open grid follows its keys, ignores repeats, and leaves to the app what is not for it")
func typingInTheGrid() throws {
    let listener = KeyboardListener()
    listener.openGrid()
    func frame() throws -> OverlayFrame { try #require(listener.presenter.currentFrame) }
    let whole = try frame()

    listener.expectTaken(.key(kVK_ANSI_A))
    listener.expectTaken(.key(kVK_ANSI_A, isDown: false))
    let row = try frame()
    #expect(row.stage == .rowSelected && row.presentationGeneration > whole.presentationGeneration)

    // C means nothing here. The app does not get it: the person types for the grid.
    listener.expectTaken(.key(kVK_ANSI_C))
    listener.expectTaken(.key(kVK_ANSI_C, isDown: false))
    // The app gets a key that types nothing and has no job, and a modifier key.
    listener.expectPassed(.key(kVK_ForwardDelete))
    listener.expectPassed(.modifier(kVK_Shift, flags: .maskShift))
    listener.expectPassed(.modifier(kVK_Shift, flags: []))
    #expect(try frame() == row)

    listener.expectTaken(.key(kVK_ANSI_S))
    let cell = try frame()
    #expect(cell.stage == .cellSelected)
    // S stays down, and its repeats do not count.
    listener.expectTaken(.key(kVK_ANSI_S).repeated)
    listener.expectTaken(.key(kVK_ANSI_S, isDown: false))
    #expect(try frame() == cell)
}

/// The drag key holds the button of the mouse, so a key could do something to the item in the app. This begins before
/// the item is picked up.
@Test("After the drag key, the app gets no key at all, but macOS still gets its own ones", arguments: [
    kVK_Home, kVK_End, kVK_ForwardDelete, kVK_Help, kVK_ANSI_KeypadClear, kVK_JIS_Eisu, kVK_JIS_Kana, kVK_F5,
])
func otherKeysAfterTheDragKey(key: Int) throws {
    let listener = KeyboardListener()
    try listener.turnOnPointerActions()
    listener.openGrid()
    for isDown in [true, false] { listener.expectPassed(.key(key, isDown: isDown)) }
    listener.type(kVK_ANSI_U)
    listener.expectTaken(.key(key))
    listener.expectTaken(.key(key).repeated)
    listener.expectTaken(.key(key, isDown: false))
    for name in ["MissionControl", "Focus"] {
        let code = Int(try #require(codeOfKey(name)))
        for isDown in [true, false] { listener.expectPassed(.key(code, isDown: isDown)) }
    }
    #expect(listener.presenter.currentFrame?.statusText.hasPrefix("Drag") == true)
}

@Test("In the open grid, an arrow key nudges the point. With Control, it goes to macOS",
      arguments: [(kVK_UpArrow, "up"), (kVK_DownArrow, "down"), (kVK_LeftArrow, "left"), (kVK_RightArrow, "right")])
func arrowKeys(key: Int, direction: String) throws {
    let listener = KeyboardListener()
    listener.openGrid()
    for isDown in [true, false] { listener.expectPassed(.key(key, isDown: isDown, flags: .maskControl)) }
    for isDown in [true, false] { listener.expectTaken(.key(key, isDown: isDown)) }
    #expect(try #require(listener.presenter.currentFrame).statusText.hasPrefix("Nudge · 1 point \(direction)"))
}

@Test("A click in an app closes the grid. Arpino's own click, a release and scrolling do not")
func clicksWhileTheGridIsOpen() {
    for click in [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown] {
        let listener = KeyboardListener(label: "event type \(click.rawValue)")
        listener.openGrid()
        listener.expectPassed(.button(click).fromArpino())
        for release in [CGEventType.leftMouseUp, .rightMouseUp, .otherMouseUp] {
            listener.expectPassed(.button(release))
        }
        for scroll in ScrollKind.allCases { listener.expectPassed(.scroll(scroll)) }
        listener.expectOpenedOnce()
        listener.expectPassed(.button(click))
        listener.expectClosed()
    }
}

@Test("A click in an app also ends a drag that has not picked up its item yet",
      arguments: [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown])
func clickBeforeThePickup(click: CGEventType) throws {
    let listener = KeyboardListener()
    try listener.turnOnPointerActions()
    listener.openGrid()
    listener.type(kVK_ANSI_U, kVK_ANSI_A, kVK_ANSI_Y, kVK_ANSI_H)
    #expect(listener.presenter.currentFrame?.statusText.hasPrefix("Item selected") == true)
    listener.expectPassed(.button(click))
    listener.expectClosed()
}

/// The emergency brake. Another app can have reserved a hot key with the same keys.
@Test("The listener takes the shortcut for Pause before all others, and also its repeats and its release",
      arguments: ["nothing is open", "the grid is open", "a mouse button is down"])
func pauseShortcut(state: String) {
    let listener = KeyboardListener(label: state)
    if state == "the grid is open" { listener.openGrid() }
    if state == "a mouse button is down" {
        listener.mac.heldInput.value = [.button(0)]
        listener.expectPassed(.button(.leftMouseDown))
    }
    for count in 1...2 {
        listener.expectTaken(.pauseShortcut)
        listener.expectTaken(.pauseShortcut.repeated)
        // Command is up first.
        listener.expectTaken(.key(kVK_ANSI_P, isDown: false, flags: [.maskControl, .maskAlternate]))
        #expect(listener.pauses.value == count)
    }
}

@Test("Without its modifiers, the key for Pause goes where all others go, also if its last release was lost")
func pauseKeyAlone() {
    let listener = KeyboardListener()
    func typeP() {
        listener.expectPassed(.key(kVK_ANSI_P))
        listener.expectPassed(.key(kVK_ANSI_P).repeated)
        listener.expectPassed(.key(kVK_ANSI_P, isDown: false))
    }
    typeP()
    listener.expectTaken(.pauseShortcut)
    typeP()

    // Another key in between changes nothing.
    listener.expectTaken(.pauseShortcut)
    for isDown in [true, false] { listener.expectPassed(.key(kVK_ANSI_D, isDown: isDown)) }
    listener.expectTaken(.key(kVK_ANSI_P, isDown: false))
    // macOS can hide a press and show its release. The app in front got that press.
    listener.expectPassed(.key(kVK_ANSI_P, isDown: false))
    #expect(listener.pauses.value == 2)
}

/// Something else can be at the spot then. A page that glides on after a flick comes to rest before anybody aims, and
/// Arpino scrolls only when the person asks for it.
@Test("If the person scrolls between the click key and the click, the grid closes and nothing is clicked",
      arguments: ScrollKind.allCases)
func scrollBeforeTheClick(kind: ScrollKind) throws {
    let listener = KeyboardListener()
    try listener.turnOnPointerActions()
    listener.openGrid()
    listener.type(kVK_ANSI_A)
    // The click comes when the key is up again.
    listener.expectTaken(.key(kVK_Space))
    listener.expectPassed(.scroll(kind).fromArpino())
    #expect(listener.runtime.condition.status == .modeOpen)
    listener.expectPassed(.scroll(kind))
    #expect(listener.runtime.condition.status == (kind.isNewInput ? .modeClosed(.clickCancelledByScroll) : .modeOpen))
}

@Test("When macOS switches the listener off, the listener reports it and ends, and the app gets the event",
      arguments: [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput])
func listenerIsSwitchedOff(type: CGEventType) {
    let listener = KeyboardListener(), motion = listener.pageMotion, before = motion.revision

    let event = CGEvent.key(kVK_ANSI_A)
    #expect(listener.disable(by: type, with: event) === event)
    #expect(listener.ends.value == [.reportsTheFailure, .stopsItsRunLoop])
    // From here on nobody sees whether the page moves.
    #expect(!motion.isUnchanged(since: before) && !motion.isStill(since: motion.revision))
}
