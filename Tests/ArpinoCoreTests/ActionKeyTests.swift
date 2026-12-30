import Testing
@testable import ArpinoCore

/// These keys act when they are let go. So the release must belong to a press that still counts.
@Suite("The keys that click, repeat and drag")
struct ActionKeyTests {
    // MARK: The confirm key and the click keys

    @Test("Each click key has its own click, which comes with its release and has the modifiers of its press",
          arguments: [
        ("Space", PointerSelection.default), ("Z", PointerSelection(clickCount: .two)),
        ("X", PointerSelection(button: .middle)), ("N", PointerSelection(button: .secondary)), ("Return", nil),
    ] as [(String, PointerSelection?)], [SessionMode.grid, .quick])
    func clickKeys(_ key: (name: String, click: PointerSelection?), mode: SessionMode) throws {
        for modifiers in [[], [.command], [.shift, .option]] as [Set<KeyModifier>] {
            let kernel = try SafetyKernel.withOpen(mode)
            let click = ClickKeyPress(key: key.name, selection: key.click, modifiers: modifiers)
            #expect(kernel.press(key.name, modifiers) == .consume(.clickKeyPressed(click)))
            #expect(kernel.keepHolding(key.name) == .consume())
            #expect(kernel.release(key.name, [.control]) == .consume(.clickKeyReleased(click)))
        }
    }

    @Test("Another key in between leaves a held click key alone", arguments: ["Return", "Space"], [
        SessionMode.grid, .quick,
    ])
    func clickKeyIsPatient(key: String, mode: SessionMode) throws {
        let kernel = try SafetyKernel.withOpen(mode)
        kernel.press(key)
        for (other, change) in [
            ("PageUp", KeyIntent.cycleAction), ("PageDown", .cycleButton), ("V", .cycleClickCount),
        ] {
            #expect(kernel.press(other) == .consume(change))
            #expect(kernel.release(other) == .consume())
        }
        #expect(kernel.release(key).intent.clickKey?.key == key)
    }

    @Test("While a key that clicks is held, no other key clicks, and no drag begins", arguments: [
        ("Space", "Z"), ("Space", "Return"), ("Space", "U"), ("Return", "Space"), ("Return", "U"),
    ])
    func oneKeyAtATime(held: String, other: String) throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        #expect(kernel.press(held).intent != .none)
        #expect(kernel.press(other) == .consume())
        #expect(kernel.release(other) == .consume())
        #expect(kernel.release(held).intent != .none)
    }

    // MARK: The repeat key

    @Test("The repeat key repeats the last click when it is let go, whatever else is held")
    func repeatKey() throws {
        for held in [nil, "A", "F1"] {
            let kernel = try SafetyKernel.withOpen(.grid, .testing.with(\.repeatKey, "I"))
            if let held { kernel.press(held) }
            #expect(kernel.press("I", [.shift]) == .consume(.repeatKeyPressed))
            #expect(kernel.keepHolding("I") == .consume())
            #expect(kernel.release("I", [.command]) == .consume(.repeatKeyReleased))
        }
    }

    /// The runtime decides which of the two Tab means. Only it knows whether there is a found control.
    @Test("As the repeat key, Tab can still go to the next found control")
    func tabAsRepeatKey() throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        #expect(kernel.press("Tab") == .consume(.cycleGuidedCandidate(reverse: false)))
        #expect(kernel.release("Tab") == .consume(.repeatKeyReleased))
    }

    // MARK: The drag key

    @Test("The drag key tells when it is pressed and when it is let go", arguments: [SessionMode.grid, .free])
    func dragKey(mode: SessionMode) throws {
        let kernel = try SafetyKernel.withOpen(mode)
        let press = kernel.press("U", [.option])
        let drag = try #require(press.intent.dragKey)
        #expect(press == .consume(.dragKeyPressed(drag)) && drag.control == .defaults && drag.modifiers == [.option])
        #expect(kernel.keepHolding("U") == .consume())
        #expect(kernel.release("U") == .consume(.dragKeyReleased(drag)))
        #expect(kernel.press("U").intent.dragKey != drag)
    }

    @Test("In Free Mode, the drag key does nothing while a mouse-button key is held")
    func dragKeyNextToAButton() throws {
        let kernel = try SafetyKernel.withOpen(.free)
        kernel.press("Space")
        #expect(kernel.press("U") == .consume() && kernel.release("U") == .consume())
    }

    // MARK: A press that no longer counts

    @Test("A key that clicks, repeats or drags does nothing if its mode has closed while it was held",
          arguments: ["Return", "Z", "Tab", "U"])
    func modeClosesWhileHeld(key: String) throws {
        let kernel = SafetyKernel.ready()
        _ = try kernel.open(.grid, pressing: key)
        kernel.forceFailOpen()
        #expect(kernel.release(key) == .consume())
    }

    @Test("A key that clicks, repeats or drags does nothing in the next mode if it was pressed in the last one",
          arguments: ["Return", "Z", "Tab", "U"])
    func nextModeOpensWhileHeld(key: String) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.press(key)
        stage.tap("Escape")
        stage.openGrid()
        stage.tap("A")
        let frame = stage.frame
        #expect(stage.release(key) == .consume)
        #expect(stage.frame == frame && stage.pointer.events.isEmpty)
    }

    // MARK: Other settings

    @Test("With other settings, other keys act, and the old ones have no job any more")
    func otherSettings() throws {
        let kernel = try SafetyKernel.withOpen(.grid, otherKeys)
        #expect(kernel.meaning(of: "Space")
            == .clickKeyPressed(ClickKeyPress(key: "Space", selection: nil, modifiers: [])))
        #expect(kernel.meaning(of: "Z") == .cycleAction)
        #expect(kernel.meaning(of: "F9").clickKey?.selection == PointerSelection(clickCount: .two))
        #expect(kernel.meaning(of: "I").dragKey != nil)
        #expect(kernel.press("PageUp") == .passThrough)
        // These two type something: a new line and a letter.
        for key in ["Return", "U"] { #expect(kernel.press(key) == .consume()) }
    }
}

// MARK: - Helpers

private extension SafetyKernel {
    /// Opens a mode and presses a key in it.
    func open(_ mode: SessionMode, pressing key: String) throws -> SessionToken {
        let session = try open(mode)
        press(key)
        return session
    }

    /// What the press of a key means. The key goes up again.
    func meaning(of key: String) -> KeyIntent {
        defer { release(key) }
        return press(key).intent
    }
}

/// Space is the confirm key, and the keys for the drag, for a double click and for another click have moved too.
private let otherKeys = try! RuntimeSettings.testing([
    "drag.key": "I", "actions.confirm": "Space", "actions.nextAction": "Z", "actions.click": "F8",
    "actions.doubleClick": "F9",
])
