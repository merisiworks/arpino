import Testing
@testable import ArpinoCore

/// The modifiers that are down when a key asks for a click belong to that click, as with a mouse. They can come up
/// before the key does.
@Suite("The modifiers of a click")
struct ClickModifierTests {
    /// What a click key clicks.
    enum Target: CaseIterable {
        case cell, suggestion, label

        /// The target is chosen. A click key comes next.
        func stage() throws -> RuntimeStage {
            let stage = RuntimeStage(isGuided: self == .suggestion)
            switch self {
            case .cell:
                stage.openGrid()
                stage.tap("A", "Y")
            case .suggestion:
                stage.openGrid()
                stage.tap("A", "Y", "H")
                try stage.findButton()
            case .label:
                try stage.openQuickMode()
                stage.tap("A")
            }
            return stage
        }

        /// The app says that the control is still there.
        func confirm(on stage: RuntimeStage) throws {
            switch self {
            case .cell: break
            case .suggestion: try stage.confirmSuggestion()
            case .label: try stage.confirmControl()
            }
        }
    }

    @Test("The click of each click key has them, on its presses and releases", arguments: Target.allCases, [
        ("Space", PointerButton.primary, 1), ("Return", .primary, 1), ("Z", .primary, 2), ("N", .secondary, 1),
        ("X", .middle, 1),
    ])
    func clickKeys(target: Target, key: (name: String, button: PointerButton, count: Int)) throws {
        for modifiers in anyModifiers {
            let stage = try target.stage()
            stage.press(key.name, modifiers)
            stage.release(key.name)
            try target.confirm(on: stage)
            #expect(Array(stage.pointer.events.dropFirst()) == click(key.button, count: key.count, with: modifiers))
            #expect(stage.pointer.events.first?.modifiers == [], "the way there has none")
            stage.expectAtRest()
        }
    }

    /// Control can open a context menu. Nobody wants that from a key press whose end macOS has hidden.
    @Test("If macOS has hidden the release of a click key, only its next press clicks, with its own modifiers",
          arguments: Target.allCases)
    func hiddenRelease(target: Target) throws {
        let stage = try target.stage()
        stage.press("Space", [.control])
        stage.hideRelease(of: "Space")
        stage.press("Space", [.shift])
        stage.release("Space")
        try target.confirm(on: stage)
        #expect(Array(stage.pointer.events.dropFirst()) == click(with: [.shift]))
        stage.expectAtRest()
    }

    @Test("The letter that chooses the spot means the same spot both times, so its next release clicks there")
    func hiddenReleaseOfTheLastLetter() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.hideRelease(of: "H")
        stage.press("H")
        #expect(stage.pointer.requests.isEmpty)
        stage.release("H")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 1384, y: 21)))
        stage.expectAtRest()
    }

    @Test("A letter that clicks has none, because the letters ignore modifiers")
    func lastLetter() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H", [.command])
        stage.release("H", [.command])
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 1384, y: 21)))
        #expect(stage.pointer.events.allSatisfy { $0.modifiers.isEmpty })
    }

    @Test("In Continuous Grid, the repeat key repeats the last click with them, whatever is held then")
    func repeatKey() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A")
        stage.press("Space", [.command])
        stage.release("Space")
        stage.tap("Tab")
        stage.press("Tab", [.shift])
        stage.release("Tab")
        let events = stage.pointer.events
        #expect(events.count == 9 && events.filter { !$0.modifiers.isEmpty }.count == 6)
        #expect(events.allSatisfy { $0.modifiers.isSubset(of: [.command]) })
    }

    @Test("While Quick Mode stays open, each click has its own")
    func picking() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .checkBox]))
        stage.tap("B")
        for (label, modifiers) in [("A", [.shift]), ("S", [])] as [(String, Set<KeyModifier>)] {
            stage.tap(label)
            stage.press("Space", modifiers)
            stage.release("Space")
            try stage.confirmControl()
            #expect(stage.pointer.events.suffix(2).allSatisfy { $0.modifiers == modifiers })
        }
    }

    // MARK: Free Mode and drags

    @Test("In Free Mode, each mouse-button key has them for as long as it holds its button", arguments: [
        ("Space", PointerButton.primary), ("R", .secondary), ("E", .middle), ("Q", .back), ("F", .forward),
    ])
    func buttonKeys(key: String, button: PointerButton) {
        for modifiers in anyModifiers {
            let stage = RuntimeStage(.steady)
            stage.openFreeMode()
            stage.press(key, modifiers)
            stage.press("D")
            stage.advance(by: .milliseconds(10))
            stage.release("D")
            stage.release(key)
            let events = stage.pointer.events
            #expect(events.count == 3 && events.allSatisfy { $0.modifiers == modifiers })
            #expect(events.first?.primitive == .buttonDown(button) && events.last?.primitive == .buttonUp(button))
        }
    }

    @Test("The key that clicks and closes Free Mode has them too")
    func clickAndExit() {
        for modifiers in anyModifiers {
            let stage = RuntimeStage()
            stage.openFreeMode()
            stage.press("Return", modifiers)
            stage.release("Return")
            #expect(stage.pointer.events == click(with: modifiers))
            stage.expectAtRest()
        }
    }

    @Test("The press of the drag key that picks the item up decides for the whole drag. Its other presses do not count",
          arguments: [true, false])
    func dragKey(startsInFreeMode: Bool) {
        let stage = RuntimeStage()
        if startsInFreeMode {
            stage.openFreeMode()
        } else {
            stage.openGrid()
            stage.press("U", [.control])
            stage.release("U")
            stage.tap("A", "Y", "H")
        }
        stage.press("U", [.option])
        stage.release("U")
        if startsInFreeMode { stage.tap("G") }
        stage.tap("H")
        stage.press("U", [.shift])
        stage.release("U")
        let drag = stage.pointer.events.drop { !$0.primitive.isPress }
        #expect(drag.count > 3 && drag.allSatisfy { $0.modifiers == [.option] })
        #expect(drag.last?.primitive == .buttonUp(.primary) && stage.pointer.heldButtons.isEmpty)
    }

    // MARK: Helpers

    private func click(
        _ button: PointerButton = .primary, count: Int = 1, with modifiers: Set<KeyModifier>
    ) -> [FakePointer.Event] {
        [PointerEffectPrimitive].click(button, count: count).map { .init(primitive: $0, modifiers: modifiers) }
    }
}

/// None, each one, and all of them.
private let anyModifiers: [Set<KeyModifier>] = [[]] + KeyModifier.allCases.map { [$0] } + [Set(KeyModifier.allCases)]
