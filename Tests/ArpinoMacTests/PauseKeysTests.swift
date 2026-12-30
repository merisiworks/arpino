import Carbon.HIToolbox
import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

private let every: Set<KeyModifier> = [.control, .option, .shift, .command]

/// The Pause keys with a person who presses them. Only the hot key is real. Hardly anybody uses F18, F19 or F20 with
/// all four modifiers.
@MainActor
private final class PausePerson {
    var heldKeys: Set<String> = []
    private let stops = Locked(0)
    /// For each press that counted: whether the listener had stopped everything before.
    private(set) var actions: [Bool] = []
    var pauses: Int { actions.count }
    /// The seconds since the Mac started.
    var time = 0.0
    /// When Arpino looks at the keyboard again, in seconds, and what it does then.
    private(set) var looks: [(seconds: Double, action: @MainActor () -> Void)] = []
    private(set) var keys: PauseKeys!

    init(_ chord: KeyChord? = nil, for runtime: AppRuntime? = nil) {
        keys = PauseKeys(
            isDown: { [unowned self] in heldKeys.contains($0) }, after: { [unowned self] in looks.append(($0, $1)) },
            now: { [unowned self] in time }, stop: { [stops] in stops.increment(); runtime?.setPaused(true) },
            action: { [unowned self] in actions.append($0) })
        if let chord { keys.install(chord) }
    }

    /// The keyboard listener gets this press. True if Arpino takes it, and everything that follows has happened.
    func listenerTakes(_ chord: KeyChord) async -> Bool {
        let before = (stops: stops.value, pauses: pauses)
        guard keys.take(chord) else {
            #expect(stops.value == before.stops)
            return false
        }
        #expect(stops.value == before.stops + 1 && pauses == before.pauses, "everything stops first")
        return await eventually { self.pauses == before.pauses + 1 }
    }

    /// Arpino looks at the keyboard again. True if it will do so once more.
    func letArpinoLookAgain() -> Bool {
        let due = looks
        looks = []
        for look in due { look.action() }
        return !looks.isEmpty
    }
}

/// One after the other, because they share the hot keys of this Mac.
@MainActor
@Suite("The keys for Pause", .serialized)
struct PauseKeysTests {
    private let chord = KeyChord(physicalKey: "F19", modifiers: every)

    @Test("macOS gets the key code and the modifiers of the shortcut")
    func keys() {
        #expect(PauseKeys.keyCode(for: "P") == UInt32(kVK_ANSI_P))
        #expect(PauseKeys.keyCode(for: "NotAKey") == nil)
        #expect(PauseKeys.carbonModifiers([.control, .option, .command]) == UInt32(controlKey | optionKey | cmdKey))
        #expect(PauseKeys.carbonModifiers([.shift, .control]) == UInt32(shiftKey | controlKey))
    }

    @Test("While a key is recorded or the menu is open, neither the listener nor a hot key takes the keys")
    func suspension() async {
        let person = PausePerson(), keys = person.keys!
        #expect(keys.working == nil && !keys.areTaken)
        #expect(await !person.listenerTakes(chord))
        // Each change of a setting installs the same keys again.
        for _ in 1...2 { keys.install(chord) }
        #expect(keys.hotKey != nil && keys.working == chord)
        #expect(await person.listenerTakes(chord))
        #expect(await !person.listenerTakes(KeyChord(physicalKey: "F19", modifiers: [.command])))

        keys.keyIsRecorded = true
        #expect(keys.hotKey == nil && keys.working == chord)
        #expect(await !person.listenerTakes(chord))

        // Both can come together, and either can end first.
        keys.menuIsOpen = true
        keys.keyIsRecorded = false
        #expect(keys.hotKey == nil && keys.working == chord)
        #expect(await !person.listenerTakes(chord))
        let new = KeyChord(physicalKey: "F20", modifiers: every)
        keys.install(new)
        #expect(keys.hotKey == nil && keys.working == new)
        #expect(await !person.listenerTakes(new))
        keys.menuIsOpen = false
        #expect(keys.hotKey != nil && keys.working == new)
        #expect(await person.listenerTakes(new))
        #expect(await !person.listenerTakes(chord))
    }

    @Test("If macOS refuses the hot key, Arpino says so, and the listener takes the keys all the same")
    func refusal() async {
        let unknown = PausePerson(KeyChord(physicalKey: "NotAKey", modifiers: every))
        #expect(unknown.keys.hotKey == nil && unknown.keys.areTaken && unknown.keys.working == nil)

        // macOS gives the same keys to one program only one time.
        let chord = KeyChord(physicalKey: "F18", modifiers: every)
        var first: PausePerson? = PausePerson(chord)
        let second = PausePerson(chord)
        #expect(first?.keys.working == chord)
        #expect(second.keys.hotKey == nil && second.keys.areTaken && second.keys.working == nil)
        #expect(await second.listenerTakes(chord))
        first = nil
        second.keys.install(chord)
        #expect(second.keys.hotKey != nil && second.keys.working == chord && !second.keys.areTaken)
    }

    /// What the person has begun when they press the Pause keys.
    enum Begun: CaseIterable {
        /// They have chosen a spot. The click key comes only after the Pause keys.
        case choice
        /// The click key is down, and its release would click.
        case heldClickKey
        /// They have clicked a label, and its app has not answered yet whether that control is still there.
        case lastQuestion
        case drag

        func happens(on stage: RuntimeStage) throws {
            switch self {
            case .choice, .heldClickKey:
                stage.openGrid()
                stage.tap("A", "Y")
                if self == .heldClickKey { stage.press("Return") }
            case .lastQuestion:
                try stage.openQuickMode()
                stage.tap("A", "Space")
                #expect(stage.controls.checks.count == 1)
            case .drag:
                stage.openFreeMode()
                stage.press("Space")
                #expect(stage.pointer.heldButtons == [.primary])
            }
        }
    }

    /// This test has the main thread, so whatever must happen there waits until the test waits itself.
    @Test("Everything stops at once, also while the main thread is busy, and no key after the Pause keys clicks",
          arguments: Begun.allCases)
    func pauseAtOnce(begun: Begun) async throws {
        let stage = RuntimeStage(.steady), person = PausePerson(chord, for: stage.runtime), keys = person.keys!
        let router = MacActivationTapEventRouter(
            runtime: stage.runtime, takesForPause: { keys.take($0) }, reportTapFailure: {}, isDown: { _ in false },
            stopCurrentRunLoop: {})
        try begun.happens(on: stage)

        let press = CGEvent.key(kVK_F19, flags: [.maskControl, .maskAlternate, .maskShift, .maskCommand])
        #expect(router.route(type: .keyDown, event: press) == nil && person.pauses == 0)
        #expect(stage.frame == nil && stage.phase == .paused)
        for isDown in begun == .heldClickKey ? [false] : [true, false] {
            _ = router.route(type: isDown ? .keyDown : .keyUp, event: .key(kVK_Return, isDown: isDown))
        }
        stage.controls.checks.last?.confirm()
        stage.settle()
        #expect(stage.pointer.primitives == (begun == .drag ? .click() : []))
        #expect(await eventually { person.pauses == 1 })
    }

    // The listener stops with the Pause. If the key stays down for longer, macOS sees a repeat of the press first, and
    // reports that as a new press of the hot key.

    @Test("A key that stays down after a Pause does not resume Arpino. The next press does")
    func heldKey() async {
        let person = PausePerson(chord)
        person.heldKeys = ["F19"]
        #expect(await person.listenerTakes(chord))
        #expect(person.letArpinoLookAgain())
        person.keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == 1)
        #expect(!person.letArpinoLookAgain(), "macOS reports a held key only one time")
        person.keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == 2)
    }

    @Test("After a short press, the next one counts at once", arguments: [false, true])
    func shortPress(isUpAtOnce: Bool) async {
        let person = PausePerson(chord)
        person.heldKeys = isUpAtOnce ? [] : ["F19"]
        #expect(await person.listenerTakes(chord))
        person.heldKeys = []
        #expect(!person.letArpinoLookAgain())
        person.keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == 2)
    }

    /// macOS cannot tell the second press from a repeat of the first one.
    @Test("Two presses within 20 milliseconds count as one", arguments: [false, true])
    func quickSecondPress(isWithinThatTime: Bool) async {
        let person = PausePerson(chord)
        person.heldKeys = ["F19"]
        #expect(await person.listenerTakes(chord))
        #expect(person.looks.map(\.seconds) == [0.02])
        if !isWithinThatTime {
            person.heldKeys = []
            #expect(!person.letArpinoLookAgain())
            person.heldKeys = ["F19"]
        }
        person.keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == (isWithinThatTime ? 1 : 2))
    }

    /// Somebody who sees nothing happen presses the keys again.
    @Test("A press of the hot key from before the end of the last action does nothing", arguments: [false, true])
    func impatientPress(listenerTakesTheFirst: Bool) async {
        let person = PausePerson(chord), keys = person.keys!
        if listenerTakesTheFirst {
            #expect(keys.take(chord))
            // The tap stops, and the main thread is still busy.
            keys.hotKeyPressed(at: 0.5)
            #expect(person.pauses == 0)
            person.time = 2
            #expect(await eventually { person.pauses == 1 })
        } else {
            person.time = 2
            keys.hotKeyPressed(at: 0)
        }
        keys.hotKeyPressed(at: 1)
        #expect(person.actions == [listenerTakesTheFirst])
        person.time = 3
        keys.hotKeyPressed(at: 2.5)
        #expect(person.actions == [listenerTakesTheFirst, false])
    }

    /// macOS makes the event of a hot key only when the main thread asks for it.
    @Test("The time of a press is when the keys went down, not when the app hears of it")
    func pressTime() throws {
        let press = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        press.timestamp = 7_250_000_000
        var event: EventRef?
        #expect(CreateEventWithCGEvent(nil, press, EventAttributes(kEventAttributeNone), &event) == noErr)
        let report = try #require(event)
        #expect(SetEventTime(report, 9) == noErr && GetEventTime(report) == 9)
        #expect(PauseKeys.pressTime(of: report) == 7.25)
    }

    @Test("The hot key does what the keys mean")
    func hotKeyEvent() throws {
        let person = PausePerson(chord)
        var event: EventRef?
        #expect(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
        let report = try #require(event)
        #expect(SendEventToEventTarget(report, GetApplicationEventTarget()) == noErr)
        #expect(person.actions == [false])
    }

    @Test("A press that the open menu took, or that was recorded in Settings, does not count again")
    func keyTakenByOthers() {
        let person = PausePerson(chord), keys = person.keys!
        keys.menuIsOpen = true
        person.heldKeys = ["F19"]
        keys.menuIsOpen = false
        keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == 0)
        person.heldKeys = []
        keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == 1)

        keys.keyIsRecorded = true
        person.heldKeys = ["F20"]
        keys.keyIsRecorded = false
        keys.install(KeyChord(physicalKey: "F20", modifiers: every))
        keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == 1)
        keys.hotKeyPressed(at: person.time)
        #expect(person.pauses == 2)
    }
}

// Every test that changes the keyboard layout is in this suite, because the layout counts for the whole process.
extension MacKeyboardLegendTests {
    @Test("While the keys for Pause lock the Mac on this layout, neither the listener nor a hot key takes them")
    func pauseKeysThatLockTheMac() async {
        // Q has the place of the backslash.
        let otherLayout = KeyLegend.make([[]: ["Backslash": "q", "Q": "\\"], [.shift]: ["Backslash": "Q"]])
        let chord = KeyChord(physicalKey: "Backslash", modifiers: [.control, .command])
        let person = PausePerson(chord), keys = person.keys!
        defer { KeyLegends.install(.unitedStates) }
        for _ in 1...2 {
            #expect(keys.hotKey != nil && keys.working == chord)
            #expect(await person.listenerTakes(chord))

            KeyLegends.install(otherLayout)
            keys.keyboardLayoutChanged()
            #expect(keys.hotKey == nil && keys.working == nil && !keys.areTaken)
            #expect(await !person.listenerTakes(chord))
            // Nor when the menu closes.
            keys.menuIsOpen = true
            keys.menuIsOpen = false
            #expect(keys.hotKey == nil)

            KeyLegends.install(.unitedStates)
            keys.keyboardLayoutChanged()
        }
    }
}
