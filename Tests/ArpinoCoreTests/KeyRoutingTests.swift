import Testing
@testable import ArpinoCore

/// Which keys an open mode keeps from the app in front, and what each of them does, with the default settings.
/// `KeyBalanceTests` follows a key from its press to its release, and `ActionKeyTests` has the keys that click.
@Suite("What each key means")
struct KeyRoutingTests {
    // MARK: The grid

    @Test("The grid gives each of its keys one meaning, whatever modifiers are held", arguments: gridKeys, modifiers)
    private func grid(_ key: KeyMeaning, _ modifiers: Set<KeyModifier>) throws {
        key.check(in: try .withOpen(.grid), modifiers)
    }

    @Test("In the grid, a wrong key types nothing into the app in front. With Control, Option or Command it goes there",
          arguments: typingKeysWithoutJob)
    func wrongKeysInTheGrid(key: String) throws { try expectForApp(key, onlyWithModifierIn: .grid) }

    @Test("In the grid, every other key goes to the app in front", arguments: ["F1", "Home", "End"])
    func otherKeysInTheGrid(key: String) throws { expectForApp(key, in: try .withOpen(.grid)) }

    @Test("Tab goes to the next found control, and Shift-Tab to the one before")
    func foundControls() throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        for (modifiers, reverse) in [([], false), ([.shift], true), ([.control], false), ([.option, .shift], true)]
            as [(Set<KeyModifier>, Bool)] {
            #expect(kernel.press("Tab", modifiers) == .consume(.cycleGuidedCandidate(reverse: reverse)))
            kernel.release("Tab")
        }
    }

    @Test("In every mode, Command-Tab and Shift-Command-Tab go to macOS", arguments: [
        SessionMode.grid, .quick, .free,
    ])
    func appSwitcher(mode: SessionMode) throws {
        for modifiers in [[.command], [.shift, .command]] as [Set<KeyModifier>] {
            expectForApp("Tab", modifiers, in: try .withOpen(mode))
        }
    }

    /// With Shift-Command-3, what Arpino shows can be a part of the picture.
    @Test("In every mode, the shortcuts for a picture of the screen go to macOS, also if the digit has a job there",
          arguments: ["3", "4", "5", "6"], [[.shift, .command], [.control, .shift, .command]] as [Set<KeyModifier>])
    func pictureOfTheScreen(digit: String, modifiers: Set<KeyModifier>) throws {
        let clicks = try RuntimeSettings.testing(["actions.click": .string(digit)])
        let steers = try RuntimeSettings.testing(["freeMode.keys.up": .string(digit)])
        for kernel in [
            try .withOpen(.grid, clicks), try .withOpen(.quick, clicks), try .withOpen(.free, steers),
            try searchingKernel(), try draggingKernel(freeMode: false),
        ] as [SafetyKernel] {
            expectForApp(digit, modifiers, in: kernel)
        }
        #expect(try searchingKernel().press(digit, [.shift]) == .consume(.nameKey(digit, [.shift])))
    }

    /// Whoever locks the Mac may go away without a look at the screen.
    @Test("In every mode, the shortcut that locks the Mac goes to macOS, although Q has a job there")
    func lockingTheMac() throws {
        for kernel in [
            try .withOpen(.grid), try .withOpen(.quick), try .withOpen(.free), try searchingKernel(),
            try draggingKernel(freeMode: false),
        ] as [SafetyKernel] {
            for modifiers in [[], [.command], [.shift, .command], [.control]] as [Set<KeyModifier>] {
                #expect(kernel.press("Q", modifiers).routing == .consume)
                kernel.release("Q")
            }
            expectForApp("Q", [.control, .command], in: kernel)
        }
    }

    /// The keyboard listener has taken it before, unless a window records keys or the Arpino menu is open.
    @Test("No mode takes the shortcut for Pause, even if its key has a job there", arguments: [
        SessionMode.grid, .quick, .free,
    ])
    func pause(mode: SessionMode) throws {
        let kernel = try SafetyKernel.withOpen(mode, try .testing(["shortcuts.pause": "control+option+W"]))
        expectForApp("W", [.control, .option], in: kernel)
        #expect(kernel.press("W", [.control]).routing == .consume)
    }

    // MARK: Quick Mode

    @Test("Quick Mode gives each of its keys one meaning, whatever modifiers are held",
          arguments: quickModeKeys, modifiers)
    private func quickMode(_ key: KeyMeaning, _ modifiers: Set<KeyModifier>) throws {
        key.check(in: try .withOpen(.quick), modifiers)
    }

    @Test("In Quick Mode, a wrong key types nothing into the app in front either",
          arguments: typingKeysWithoutJob + ["C", "U", "LeftBracket", "Comma"])
    func wrongKeysInQuickMode(key: String) throws { try expectForApp(key, onlyWithModifierIn: .quick) }

    @Test("In Quick Mode, every other key goes to the app in front", arguments: ["F1", "Home", "ArrowDown"])
    func otherKeysInQuickMode(key: String) throws { expectForApp(key, in: try .withOpen(.quick)) }

    // MARK: Typing a name in Quick Mode

    @Test("While the person types a name, every letter and digit is text, also a letter that clicks or drags",
          arguments: ["A", "B", "C", "M", "N", "U", "V", "X", "Z", "0", "9", "Keypad7"], modifiers)
    func nameText(key: String, modifiers: Set<KeyModifier>) throws {
        let kernel = try searchingKernel()
        #expect(kernel.press(key, modifiers) == .consume(.nameKey(key, modifiers)))
        #expect(kernel.keepHolding(key, modifiers) == .consume())
        #expect(kernel.release(key, modifiers).routing == .consume)
    }

    @Test("While the person types a name, Space clicks, Return confirms and Delete takes back a letter")
    func actionsWhileTyping() throws {
        let kernel = try searchingKernel()
        for click in clickKeys.filter({ ["Space", "Return"].contains($0.key) }) { click.check(in: kernel) }
        #expect(kernel.press("Delete") == .consume(.undo))
    }

    @Test("If the click key and the confirm key type a letter, Return confirms while the person types a name",
          arguments: modifiers)
    func returnWhileTyping(modifiers: Set<KeyModifier>) throws {
        let settings = try RuntimeSettings.testing(["actions.click": "O", "actions.confirm": "P"])
        let kernel = SafetyKernel.ready(settings), session = try kernel.open(.quick)
        // Outside a search, Return has no job here.
        #expect(kernel.press("Return").intent == .none)
        kernel.release("Return")
        kernel.setQuickSearchActive(true, for: session)
        KeyMeaning("O", .nameKey("O", modifiers)).check(in: kernel, modifiers)
        #expect(kernel.press("Return", modifiers).intent.clickKey == ClickKeyPress(
            key: "Return", selection: nil, modifiers: modifiers))
    }

    @Test("While the person types a name, Tab and the keys that type anything else do nothing",
          arguments: ["Tab", "Minus", "LeftBracket"])
    func otherKeysWhileTyping(key: String) throws { KeyMeaning(key, .none).check(in: try searchingKernel()) }

    @Test("A second slash asks for the whole name")
    func secondSlash() throws { KeyMeaning("Slash", .selectionKey("Slash")).check(in: try searchingKernel()) }

    @Test("While the person types a name, the shortcut for Pause is no text")
    func pauseWhileTyping() throws {
        expectForApp("P", [.control, .option, .command], in: try searchingKernel())
    }

    @Test("Letters are text only while the open session searches")
    func searchBelongsToItsSession() throws {
        let kernel = SafetyKernel.ready()
        let first = try kernel.open(.quick)
        kernel.setQuickSearchActive(true, for: first)
        kernel.forceFailOpen()
        let second = try kernel.open(.quick)
        // Outside a search, O is no key of the labels.
        KeyMeaning("O", .none).check(in: kernel)

        // The runtime can be late with news of the first session.
        kernel.setQuickSearchActive(true, for: first)
        KeyMeaning("O", .none).check(in: kernel)

        kernel.setQuickSearchActive(true, for: second)
        kernel.setQuickSearchActive(false, for: first)
        #expect(kernel.press("O") == .consume(.nameKey("O", [])))
        kernel.release("O")
        kernel.setQuickSearchActive(false, for: second)
        KeyMeaning("O", .none).check(in: kernel)
    }

    // MARK: Free Mode

    @Test("Free Mode gives each of its keys one meaning, whatever modifiers are held",
          arguments: freeModeKeys, modifiers)
    private func freeMode(_ key: KeyMeaning, _ modifiers: Set<KeyModifier>) throws {
        key.check(in: try .withOpen(.free), modifiers)
    }

    @Test("In Free Mode, every other key goes to the app in front", arguments: [
        "P", "Z", "X", "V", "B", "H", "1", "Tab", "Delete", "PageUp", "LeftBracket",
    ])
    func otherKeysInFreeMode(key: String) throws { expectForApp(key, in: try .withOpen(.free)) }

    @Test("In Free Mode, a modifier changes nothing for them: they still go to the app", arguments: ["P", "Z", "Tab"])
    func shortcutsInFreeMode(key: String) throws { expectForApp(key, [.control], in: try .withOpen(.free)) }

    @Test("If the settings give an arrow key a job in Free Mode, it has only that job there",
          arguments: arrowKeys, [[], [.shift]] as [Set<KeyModifier>])
    func arrowWithAJob(_ arrow: (key: String, direction: Direction), modifiers: Set<KeyModifier>) throws {
        for (place, intent) in [
            ("freeMode.keys.up", { .freeModeDirection(.up, isHeld: $0) }),
            ("freeMode.keys.scrollUp", { .freeModeScrollDirection(.up, isHeld: $0) }),
        ] as [(SettingsPlace, (Bool) -> KeyIntent)] {
            let kernel = try SafetyKernel.withOpen(.free, .testing([place: .string(arrow.key)]))
            KeyMeaning(held: arrow.key, intent).check(in: kernel, modifiers)
        }
    }

    @Test("Keys that move, change the speed and press a button can be held together")
    func heldTogether() throws {
        let kernel = try SafetyKernel.withOpen(.free)
        let held = freeModeKeys.filter { ["W", "D", "J", "L", "Space"].contains($0.key) }
        for key in held { #expect(kernel.press(key.key) == .consume(key.press([]))) }
        for key in held { #expect(kernel.release(key.key) == .consume(key.release([]))) }
    }

    @Test("One mouse-button key works at a time. The second one does nothing")
    func twoButtonKeys() throws {
        let kernel = try SafetyKernel.withOpen(.free)
        kernel.press("Space")
        KeyMeaning("R", .none).check(in: kernel)
        #expect(kernel.release("Space") == .consume(.freeModeButton(.primary, isHeld: false)))
        #expect(kernel.press("R") == .consume(.freeModeButton(.secondary, isHeld: true)))
    }

    // MARK: The key that clicks and leaves Free Mode

    @Test("In Free Mode, Return is a second key for the left button")
    func clickAndLeave() throws {
        let kernel = try SafetyKernel.withOpen(.free)
        KeyMeaning(held: "Return") { .freeModeButton(.primary, isHeld: $0) }.check(in: kernel)
        #expect(kernel.keepHolding("Return") == .consume(), "A repeat whose press nobody saw clicks nothing")
    }

    @Test("In Free Mode, Return does nothing while a scroll key or a button key is held", arguments: ["Comma", "Space"])
    func clickAndLeaveMustWait(held: String) throws {
        let kernel = try SafetyKernel.withOpen(.free)
        kernel.press(held)
        KeyMeaning("Return", .none).check(in: kernel)
    }

    /// The keys of a fast typist overlap.
    @Test("Any other key can still be down when Return is pressed, also one from before Free Mode", arguments: [
        ("W", false), ("J", false), ("P", false), ("W", true), ("P", true),
    ])
    func clickAndLeaveBesideOtherKeys(held: String, isFromBefore: Bool) throws {
        let kernel = SafetyKernel.ready()
        if isFromBefore { kernel.press(held) }
        try kernel.open(.free)
        if !isFromBefore { kernel.press(held) }
        KeyMeaning(held: "Return") { .freeModeButton(.primary, isHeld: $0) }.check(in: kernel)
    }

    /// The runtime then makes its click after that.
    @Test("In Free Mode, the button keys and Return count while macOS still drops an item", arguments: [
        ("Return", PointerButton.primary), ("Space", .primary), ("R", .secondary),
    ])
    func buttonKeyDuringADrop(key: String, button: PointerButton) throws {
        let pointer = FakePointer(), session = try KernelSession(output: pointer), kernel = session.kernel
        let owner = try session.pickUp(with: "Space"), decisions = Collector<KeyDecision>()
        kernel.release("Space")
        pointer.once(.preparing) { decisions.append(kernel.press(key)) }
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(try decisions.first() == .consume(.freeModeButton(button, isHeld: true)))
    }

    @Test("A second press of Return without a release closes Free Mode, and Return stays with Arpino")
    func clickAndLeaveTwice() throws {
        let kernel = try SafetyKernel.withOpen(.free)
        kernel.press("Return")
        #expect(kernel.press("Return") == .consume(.cancel) && kernel.release("Return").routing == .consume)
    }

    // MARK: A nudge

    /// What is open, and which key is held there.
    enum Nudging: CaseIterable {
        case grid, gridWithReturn, gridWithALetter, gridWithAnItem
        case freeMode, freeModeWithAMovementKey, freeModeWithAButtonKey, freeModeWithAnItem

        func makeKernel() throws -> SafetyKernel {
            switch self {
            case .grid: return try .withOpen(.grid)
            case .gridWithReturn: return try kernel(.grid, holding: "Return")
            case .gridWithALetter: return try kernel(.grid, holding: "A")
            case .gridWithAnItem: return try draggingKernel()
            case .freeMode: return try .withOpen(.free)
            case .freeModeWithAMovementKey: return try kernel(.free, holding: "W")
            case .freeModeWithAButtonKey: return try kernel(.free, holding: "Space")
            case .freeModeWithAnItem: return try draggingKernel(freeMode: true)
            }
        }

        private func kernel(_ mode: SessionMode, holding key: String) throws -> SafetyKernel {
            let kernel = try SafetyKernel.withOpen(mode)
            kernel.press(key)
            return kernel
        }
    }

    @Test("Arrow keys nudge in the grid and in Free Mode, and go on while they are held. Shift makes ten steps of one",
          arguments: arrowKeys, [[], [.shift]] as [Set<KeyModifier>])
    func nudge(_ arrow: (key: String, direction: Direction), modifiers: Set<KeyModifier>) throws {
        for nudging in Nudging.allCases {
            let kernel = try nudging.makeKernel()
            let step = KeyDecision.consume(.nudge(arrow.direction, steps: modifiers.isEmpty ? 1 : 10))
            #expect(kernel.press(arrow.key, modifiers) == step)
            #expect(kernel.keepHolding(arrow.key, modifiers) == step)
            // Nobody saw the release before this press, but it is a step of its own all the same.
            #expect(kernel.press(arrow.key) == .consume(.nudge(arrow.direction, steps: 1)))
            #expect(kernel.release(arrow.key) == .consume())
        }
    }

    /// Command-arrow and Control-arrow belong to the app and to macOS.
    @Test("With Control, Option or Command, an arrow key goes to the app in front, in every mode",
          arguments: [SessionMode.grid, .quick, .free], [KeyModifier.control, .option, .command])
    func arrowWithModifier(mode: SessionMode, modifier: KeyModifier) throws {
        for (key, _) in arrowKeys {
            expectForApp(key, [modifier], in: try .withOpen(mode))
            expectForApp(key, [modifier, .shift], in: try .withOpen(mode))
        }
    }

    /// While the last letter of a spot is held, the others still choose.
    @Test("W, A, S and D nudge from the word of the runtime until the click key is up", arguments: ["Return", "Z", "A"])
    func nudgeWithLetters(heldKey: String) throws {
        let kernel = try SafetyKernel.withOpen(.grid), nudges = heldKey != "A"
        #expect(!kernel.setLettersNudge(true))
        kernel.press(heldKey)
        #expect(kernel.setLettersNudge(true) == nudges)
        for (key, direction) in [("W", Direction.up), ("S", .down), ("D", .right)] {
            #expect(kernel.press(key) == .consume(nudges ? .nudge(direction, steps: 1) : .selectionKey(key)))
            #expect(kernel.keepHolding(key) == .consume(nudges ? .nudge(direction, steps: 1) : .none))
            #expect(kernel.release(key) == .consume(nudges ? .none : .selectionKeyRelease(key)))
        }
        kernel.press("W")
        kernel.release(heldKey)
        #expect(kernel.keepHolding("W") == .consume())
        #expect(kernel.press("S") == .consume(.selectionKey("S")))
    }

    // MARK: While a mouse button is down

    @Test("Every key that is pressed while a click holds its button goes to the app in front",
          arguments: ["A", "Return", "Space"])
    func keysDuringAClick(key: String) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        let kernel = session.kernel
        let decisions = Collector<[KeyDecision]>()
        pointer.once(.submitted, of: \.primitive.isPress) {
            decisions.append([kernel.press(key), kernel.keepHolding(key), kernel.release(key)])
        }
        #expect(try session.perform(.click()).isComplete)
        #expect(try decisions.first() == [.passThrough, .passThrough, .passThrough])
    }

    /// Nothing refuses the second click any more, so the person already types into the app.
    @Test("From the first press of a double click on, every key goes to the app in front, also between the presses",
          arguments: 0...4, FakePointer.Moment.allCases)
    func keysDuringADoubleClick(event: Int, moment: FakePointer.Moment) throws {
        let pointer = FakePointer(), routing = Collector<KeyRouting>()
        let session = try KernelSession(output: pointer, freeMode: false), kernel = session.kernel
        let grid = session.token
        // First the pointer goes there.
        let isPressed = event > 1 || event == 1 && moment == .submitted
        pointer.once(moment, ofEvent: event) {
            #expect(kernel.clickEnds(grid) == isPressed)
            // Before the press, a key for the app would take the click back.
            if isPressed { for key in ["A", "Home"] { routing.append(kernel.press(key).routing) } }
        }
        let plan = PointerEffectPlan.moveAndClick(target: .somewhere, button: .primary, count: .two)
        #expect(try session.perform(plan).isComplete)
        #expect(pointer.primitives == .click(count: 2, at: .somewhere))
        #expect(routing.values == (isPressed ? [.passThrough, .passThrough] : []))
        // The runtime hears of the end only a moment later.
        #expect(kernel.clickEnds(grid))
        try session.reopen()
        #expect(!kernel.clickEnds(session.token))
    }

    /// For example the last letter of the spot. Otherwise the letter would appear in the text field that was clicked.
    @Test("A key that was down before the click stays with Arpino, also while the click holds its button")
    func keyHeldIntoAClick() throws {
        let pointer = FakePointer(), repeats = Collector<KeyDecision>()
        let session = try KernelSession(output: pointer, freeMode: false), kernel = session.kernel
        kernel.press("A")
        pointer.once(.submitted, of: \.primitive.isPress) { repeats.append(kernel.keepHolding("A")) }
        #expect(try session.perform(.click()).isComplete)
        #expect(try repeats.first() == .consume() && kernel.release("A") == .consume())
    }

    /// Free Mode cannot scroll and drag at once.
    @Test("While a mouse-button key drags an item, the scroll keys do nothing, and the other keys go on")
    func dragWithAButtonKey() throws {
        let session = try KernelSession(output: FakePointer()), kernel = session.kernel
        let owner = try session.pickUp(with: "Space")
        KeyMeaning(held: "W") { .freeModeDirection(.up, isHeld: $0) }.check(in: kernel)
        KeyMeaning("Comma", .none).check(in: kernel)
        KeyMeaning("R", .none).check(in: kernel)
        #expect(kernel.release("Space") == .consume(.freeModeButton(.primary, isHeld: false)))
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        KeyMeaning(held: "Comma") { .freeModeScrollDirection(.down, isHeld: $0) }.check(in: kernel)
    }

    /// M scrolls up and Comma down, so together they do not scroll. If only one of them counted later, it would scroll.
    @Test("Two scroll keys that were held before a mouse-button key drags do nothing until they are pressed again")
    func scrollKeysFromBeforeADrag() throws {
        let session = try KernelSession(output: FakePointer()), kernel = session.kernel
        kernel.press("M")
        kernel.press("Comma")
        _ = try session.pickUp(with: "Space")
        #expect(kernel.release("M") == .consume())
        #expect(kernel.heldContributions(for: session.token) == HeldContributions())
        #expect(kernel.release("Comma") == .consume() && kernel.hasOpenMode())
    }

    // MARK: While the drag key drags an item

    @Test("In the grid, the letters choose where the item of the drag key goes, and M changes to Free Mode",
          arguments: gridDragKeys, modifiers)
    private func dragInTheGrid(_ key: KeyMeaning, _ modifiers: Set<KeyModifier>) throws {
        key.check(in: try draggingKernel(), modifiers)
    }

    @Test("In Free Mode, the keys that move the pointer move the item of the drag key, and G changes to the grid",
          arguments: freeModeDragKeys, modifiers)
    private func dragInFreeMode(_ key: KeyMeaning, _ modifiers: Set<KeyModifier>) throws {
        key.check(in: try draggingKernel(freeMode: true), modifiers)
    }

    /// Command-Tab can take the item to another app, and Control-arrow to another desktop.
    @Test("In a drag, Command-Tab, the shortcut for Pause and arrow keys with Control, Option or Command go to macOS",
          arguments: [false, true])
    func shortcutDuringADrag(freeMode: Bool) throws {
        let kernel = try draggingKernel(freeMode: freeMode)
        expectForApp("Tab", [.command], in: kernel)
        expectForApp("P", [.control, .option, .command], in: kernel)
        expectForApp("ArrowRight", [.control], in: kernel)
        #expect(kernel.hasOpenMode())
    }

    /// This can happen after the stream of key events has broken.
    @Test("While the drag key drags an item, the repeat of a key whose press nobody saw does nothing",
          arguments: [("A", false), ("W", true)])
    func repeatDuringADrag(key: String, freeMode: Bool) throws {
        #expect(try draggingKernel(freeMode: freeMode).keepHolding(key) == .consume())
    }

    // MARK: While nothing is open

    @Test("While nothing is open, every key but a shortcut goes to the app in front",
          arguments: ["A", "Escape", "Space", "Tab"])
    func nothingIsOpen(key: String) { expectForApp(key, in: .ready()) }

    /// A click of Arpino would let go of what the person holds with the mouse.
    @Test("Beside a held mouse button, a shortcut goes to the app in front too")
    func besideAMouseButton() {
        let kernel = SafetyKernel.ready()
        let press = KeyEvent(
            physicalKey: "Space", phase: .down, modifiers: [.shift, .command], isBesideMouseButton: true)
        #expect(kernel.observeInput(press) == .passThrough && kernel.release("Space") == .passThrough)
        #expect(kernel.press("Space", [.shift, .command]) == .consume(.openMode(.grid)))
    }
}

// MARK: - Helpers

/// A key, and what its press and its release mean.
private struct KeyMeaning: CustomTestStringConvertible, Sendable {
    let key: String
    let press: @Sendable (Set<KeyModifier>) -> KeyIntent
    let release: @Sendable (Set<KeyModifier>) -> KeyIntent

    var testDescription: String { key }

    init(_ key: String, _ press: KeyIntent, release: KeyIntent = .none) {
        self.key = key
        self.press = { _ in press }
        self.release = { _ in release }
    }

    /// A key that counts for as long as it is held.
    init(held key: String, _ intent: (_ isHeld: Bool) -> KeyIntent) {
        self.init(key, intent(true), release: intent(false))
    }

    /// A key that clicks at its release, with the modifiers of its press. The confirm key has no click of its own.
    init(click key: String, _ selection: PointerSelection?) {
        self.key = key
        press = { .clickKeyPressed(ClickKeyPress(key: key, selection: selection, modifiers: $0)) }
        release = { .clickKeyReleased(ClickKeyPress(key: key, selection: selection, modifiers: $0)) }
    }

    /// The press counts once, however long the key stays down. The modifiers are up again before the key.
    func check(
        in kernel: SafetyKernel, _ modifiers: Set<KeyModifier> = [], sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(kernel.press(key, modifiers) == .consume(press(modifiers)), sourceLocation: sourceLocation)
        #expect(kernel.keepHolding(key, modifiers) == .consume(), sourceLocation: sourceLocation)
        #expect(kernel.release(key) == .consume(release(modifiers)), sourceLocation: sourceLocation)
    }
}

/// Without a modifier, with each one, and with all of them.
private let modifiers: [Set<KeyModifier>] = [[]] + KeyModifier.allCases.map { [$0] } + [Set(KeyModifier.allCases)]

/// These type a character, but no mode has a job for them.
private let typingKeysWithoutJob = [
    "P", "I", "O", "Backslash", "1", "Minus", "Quote", "Grave", "Section", "KeypadDecimal", "Keypad7",
]

private let arrowKeys = [
    ("ArrowUp", Direction.up), ("ArrowDown", .down), ("ArrowLeft", .left), ("ArrowRight", .right),
]

private let letters = RuntimeSettings.testing.gridKeys.keys.map {
    KeyMeaning($0, .selectionKey($0), release: .selectionKeyRelease($0))
}

/// The release of a label's letter means nothing.
private let labelLetters = RuntimeSettings.testing.gridKeys.keys.map { KeyMeaning($0, .selectionKey($0)) }

private let clickKeys = [
    KeyMeaning(click: "Return", nil), KeyMeaning(click: "Space", .default),
    KeyMeaning(click: "Z", .init(clickCount: .two)), KeyMeaning(click: "X", .init(button: .middle)),
    KeyMeaning(click: "N", .init(button: .secondary)),
]

/// The keys of the default settings that change what a click does.
private let cycleKeys = [
    KeyMeaning("PageUp", .cycleAction), KeyMeaning("PageDown", .cycleButton), KeyMeaning("V", .cycleClickCount),
]

private let gridKeys = letters + cycleKeys + clickKeys + [
    KeyMeaning("Delete", .undo),
    KeyMeaning("LeftBracket", .displayCycle(.previous)), KeyMeaning("RightBracket", .displayCycle(.next)),
    KeyMeaning("C", .assistQuery), KeyMeaning("B", .toggleContinuousGrid), KeyMeaning("M", .enterFreeMode),
    KeyMeaning("Escape", .cancel),
]

private let quickModeKeys = labelLetters + cycleKeys + clickKeys + [
    KeyMeaning("Delete", .undo),
    // Stay open after a click, and search by name.
    KeyMeaning("B", .selectionKey("B")), KeyMeaning("Slash", .selectionKey("Slash")),
    KeyMeaning("M", .enterFreeMode), KeyMeaning("Escape", .cancel),
]

private let freeModeKeys = [
    KeyMeaning(held: "W") { .freeModeDirection(.up, isHeld: $0) },
    KeyMeaning(held: "A") { .freeModeDirection(.left, isHeld: $0) },
    KeyMeaning(held: "S") { .freeModeDirection(.down, isHeld: $0) },
    KeyMeaning(held: "D") { .freeModeDirection(.right, isHeld: $0) },
    KeyMeaning(held: "J") { .freeModeSpeed(.slow, isHeld: $0) },
    KeyMeaning(held: "K") { .freeModeSpeed(.fast2, isHeld: $0) },
    KeyMeaning(held: "L") { .freeModeSpeed(.fast4, isHeld: $0) },
    KeyMeaning(held: "Semicolon") { .freeModeSpeed(.fast8, isHeld: $0) },
    KeyMeaning(held: "M") { .freeModeScrollDirection(.up, isHeld: $0) },
    KeyMeaning(held: "Comma") { .freeModeScrollDirection(.down, isHeld: $0) },
    KeyMeaning(held: "Period") { .freeModeScrollDirection(.left, isHeld: $0) },
    KeyMeaning(held: "Slash") { .freeModeScrollDirection(.right, isHeld: $0) },
    KeyMeaning(held: "Space") { .freeModeButton(.primary, isHeld: $0) },
    KeyMeaning(held: "R") { .freeModeButton(.secondary, isHeld: $0) },
    KeyMeaning(held: "E") { .freeModeButton(.middle, isHeld: $0) },
    KeyMeaning(held: "Q") { .freeModeButton(.back, isHeld: $0) },
    KeyMeaning(held: "F") { .freeModeButton(.forward, isHeld: $0) },
    KeyMeaning("Escape", .cancel),
]

/// Every key that has no meaning here is kept from the app in front all the same.
private let gridDragKeys = letters + [
    KeyMeaning("Delete", .undo), KeyMeaning("M", .enterFreeMode), KeyMeaning("Escape", .cancel),
] + ["Return", "Space", "PageUp", "C", "B", "LeftBracket", "P", "F1"].map { KeyMeaning($0, .none) }

private let freeModeDragKeys = [
    KeyMeaning(held: "W") { .freeModeDirection(.up, isHeld: $0) },
    KeyMeaning(held: "K") { .freeModeSpeed(.fast2, isHeld: $0) },
    KeyMeaning("G", .returnToGridMode), KeyMeaning("Escape", .cancel),
] + ["Return", "Space", "Comma", "P", "F1"].map { KeyMeaning($0, .none) }

/// The app in front gets the press, its repeats and the release.
private func expectForApp(
    _ key: String, _ modifiers: Set<KeyModifier> = [], in kernel: SafetyKernel,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(kernel.press(key, modifiers) == .passThrough, sourceLocation: sourceLocation)
    #expect(kernel.keepHolding(key, modifiers) == .passThrough, sourceLocation: sourceLocation)
    #expect(kernel.release(key, modifiers) == .passThrough, sourceLocation: sourceLocation)
}

/// The mode keeps this key from the app in front, but not as a part of a shortcut.
private func expectForApp(
    _ key: String, onlyWithModifierIn mode: SessionMode, sourceLocation: SourceLocation = #_sourceLocation
) throws {
    for modifiers in modifiers {
        let kernel = try SafetyKernel.withOpen(mode)
        if modifiers.isSubset(of: [.shift]) {
            KeyMeaning(key, .none).check(in: kernel, modifiers, sourceLocation: sourceLocation)
        } else {
            expectForApp(key, modifiers, in: kernel, sourceLocation: sourceLocation)
        }
    }
}

/// Quick Mode, after / began a search by name.
private func searchingKernel() throws -> SafetyKernel {
    let kernel = SafetyKernel.ready()
    kernel.setQuickSearchActive(true, for: try kernel.open(.quick))
    return kernel
}

/// The grid or Free Mode, after a tap of the drag key began a drag.
private func draggingKernel(freeMode: Bool = false) throws -> SafetyKernel {
    let kernel = try SafetyKernel.withOpen(freeMode ? .free : .grid)
    let press = try #require(kernel.press("U").intent.dragKey)
    kernel.release("U")
    guard kernel.prepareKeyDrag(press) else { throw SessionRefused() }
    return kernel
}
