import Testing
@testable import ArpinoCore

/// After B, the labels stay for the next checkbox.
@Suite("Picking several controls in Quick Mode")
struct QuickModePickingTests {
    @Test("After B, the labels stay for the next checkbox, until Escape")
    func checkboxes() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 3, roles: [.checkBox, .checkBox, .checkBox]))
        let labels = stage.frame?.quickMode?.hints
        stage.tap("B")
        let status = stage.quickStatus
        for (key, x) in [("A", 185.0), ("D", 365), ("S", 275)] {
            let spot = DesktopPoint(x: x, y: 198)
            stage.tap(key, "Space")
            try stage.confirmControl()
            #expect(Array(stage.pointer.primitives.suffix(3)) == .click(at: spot))
            #expect(stage.frame?.quickMode?.hints == labels && stage.quickStatus == status)
            // Each click needs its own label.
            stage.tap("Space")
        }
        #expect(stage.pointer.requests.count == 3 && stage.controls.checks.count == 3)
        #expect(stage.controls.searches.count == 1)
        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("For each click, only the answer about its own control counts")
    func ownAnswer() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .checkBox]))
        stage.tap("B", "A", "Space")
        try stage.confirmControl()
        stage.tap("S", "Space")
        stage.controls.checks[0].confirm()
        stage.settle()
        #expect(stage.pointer.requests.count == 1)
        try stage.confirmControl()
        #expect(stage.pointer.requests.map(\.plan.place) == [.init(x: 185, y: 198), .init(x: 275, y: 198)])
    }

    @Test("The next label can be typed at once. It counts after the click")
    func nextLabelDuringAClick() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .checkBox]))
        stage.tap("B", "A")
        stage.press("Space")
        stage.press("S")
        stage.release("Space")
        stage.release("S")
        #expect(stage.chosenLabel == "A")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 185, y: 198)) && stage.chosenLabel == "S")
    }

    /// In Quick Mode, an arrow key would go to the app in front.
    @Test("M opens Free Mode after the click, and the next key counts there", arguments: [
        ("D", DesktopPoint(x: 191, y: 198)), ("ArrowRight", DesktopPoint(x: 186, y: 198)),
    ])
    func freeModeDuringAClick(key: String, place: DesktopPoint) throws {
        let stage = RuntimeStage(.steady)
        try stage.openQuickMode(.init(roles: [.checkBox]))
        stage.tap("B", "A", "Space", "M")
        #expect(stage.press(key) == .consume)
        #expect(stage.chosenLabel == "A" && stage.pointer.events.isEmpty)
        try stage.confirmControl()
        #expect(Array(stage.pointer.primitives.prefix(3)) == .click(at: DesktopPoint(x: 185, y: 198)))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.last == place)
    }

    @Test("The key of the search by name waits too, and so does the name", arguments: [false, true])
    func searchDuringAClick(typesTheName: Bool) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .checkBox], names: ["Bold", "Italic"]))
        stage.tap("B", "A", "Space", "Slash")
        if typesTheName { stage.tap("I") }
        #expect(stage.controls.checks.count == 1 && stage.pointer.events.isEmpty)
        try stage.confirmControl()
        if !typesTheName { stage.tap("I") }
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 185, y: 198)) && stage.chosenLabel == "S")
    }

    @Test("The picking goes on after the page has moved")
    func movedPage() throws {
        let stage = try picking()
        stage.tap("Space")
        try stage.confirmControl()
        stage.runtime.pageMayMove()
        try stage.controls.latest().find(.init(count: 2, roles: [.checkBox, .checkBox]))
        stage.advance(by: .milliseconds(400))
        stage.tap("S", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.requests.map(\.plan.place) == [.init(x: 185, y: 198), .init(x: 275, y: 198)])
        #expect(stage.labels == ["A", "S"])
    }

    @Test("The picking goes on in an area of the window")
    func area() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(roles: [.checkBox]))
        stage.tap("B", "Tab", "H")
        try stage.controls.latest().find(.init(roles: [.checkBox]))
        stage.tap("A", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.requests.count == 1 && stage.labels == ["A"])
    }

    @Test("A search by name ends the picking for good", arguments: ["Slash", "Slash Delete"])
    func endOfPicking(keys: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .selectableItem], names: ["Done", "Inbox"]))
        stage.tap("B")
        #expect(stage.quickStatus.contains("Picking checkboxes"))
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        #expect(!stage.quickStatus.contains("Picking checkboxes"))
    }

    @Test("In a window without a checkbox, B does nothing")
    func noCheckbox() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.button, .selectableItem]))
        let frame = stage.frame
        stage.tap("B")
        #expect(stage.frame == frame)
    }

    @Test("Everything else closes Quick Mode as usual", arguments: [
        ("B B A Space", "B turns it off again"), ("A B Space", "B counts only before the first letter"),
        ("B S Space", "a button"), ("B A Z", "a double click"), ("B A X", "a middle click"),
        ("B A PageUp Return", "only a move"), ("B Slash B Space", "found by its name"),
    ])
    func otherClicks(keys: String, reason: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .button], names: ["Backup", "Save"]))
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        try stage.confirmControl()
        #expect(stage.pointer.requests.count == 1 && stage.phase == .ready, "\(reason)")
    }

    /// Quick Mode closes with a click on a button, so the key must not wait for the next labels.
    @Test("If M comes while the key of a click is down, Free Mode opens after the click", arguments: ["A", "S"])
    func freeMode(label: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .button]))
        stage.tap("B", label)
        stage.press("Space")
        stage.tap("M")
        stage.release("Space")
        try stage.confirmControl()
        #expect(stage.pointer.requests.count == 1 && stage.frame?.content == .freeMode)
    }

    @Test("B counts from the first moment. If there turns out to be no checkbox, it meant nothing",
          arguments: [TargetControlRole.checkBox, .button])
    func early(role: TargetControlRole) throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        let controls = ManualControlSearches.Controls(count: 2, roles: [role, .selectableItem])
        stage.tap("B")
        #expect(stage.quickStatus.contains("Picking checkboxes"))
        try search.find(controls)
        #expect(stage.quickStatus.contains("Picking checkboxes") == (role == .checkBox))
    }

    // MARK: The end

    @Test("A key for the app in front takes back the click of a key that is still down, and Quick Mode closes",
          arguments: [("F1", []), ("C", [.command])] as [(String, Set<KeyModifier>)])
    func keyForTheApp(key: String, modifiers: Set<KeyModifier>) throws {
        let stage = try picking()
        stage.press("Space")
        #expect(stage.press(key, modifiers) == .passThrough && stage.release(key) == .passThrough)
        #expect(stage.frame == nil && stage.release("Space") == .consume)
        #expect(stage.controls.checks.isEmpty && stage.press("A") == .passThrough)
    }

    @Test("After a click with the mouse, the labels do not come back, even if a checkbox was just clicked")
    func mouseClick() throws {
        let stage = try picking()
        stage.tap("Space")
        stage.pointer.beforeFinish.once { [runtime = stage.runtime] in runtime.mouseButtonPressed() }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 185, y: 198)))
        stage.expectAtRest()
    }

    @Test("If the control has changed, what was typed ahead does nothing, and the picking goes on with new labels",
          arguments: ["", "S Space", "M Space"])
    func changedControl(typedAhead: String) throws {
        let stage = try picking()
        stage.tap("Space")
        for key in typedAhead.split(separator: " ") { stage.tap(String(key)) }
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        // Somebody who types without looking goes on for a moment.
        stage.tap("M", "Space")
        let why = "Quick Mode · The control changed · Nothing was clicked"
        #expect(stage.quickStatus.hasPrefix("\(why) · Loading controls… · Picking checkboxes"))
        try stage.controls.latest().find(.init(roles: [.checkBox]))
        #expect(stage.labels == ["A"] && stage.quickStatus.hasPrefix("\(why) · Type a label"))
        #expect(stage.quickStatus.contains("Picking checkboxes"))
        #expect(stage.pointer.requests.isEmpty && stage.controls.checks.count == 1)
    }

    /// The click would have closed Quick Mode. Nothing was clicked, so it stays open, and everything is as before.
    @Test("The picking also goes on if a click on something else was refused", arguments: ["S Space", "A Z", "A X"])
    func refusedOtherClick(keys: String) throws {
        let stage = RuntimeStage(), controls = ManualControlSearches.Controls(count: 2, roles: [.checkBox, .button])
        try stage.openQuickMode(controls)
        stage.tap("B")
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        try stage.controls.latest().find(controls)
        #expect(stage.quickStatus.contains("Nothing was clicked") && stage.quickStatus.contains("Picking checkboxes"))
        stage.advance(by: .milliseconds(400))
        stage.tap("A", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.requests.count == 1 && stage.labels == ["A", "S"])
    }

    @Test("If macOS refuses the click on a checkbox, Quick Mode closes")
    func refusedClick() throws {
        let stage = try picking()
        stage.tap("Space")
        stage.pointer.decide { _ in .isRefused }
        try stage.confirmControl()
        #expect(stage.pointer.primitives.isEmpty)
        stage.expectAtRest()
    }

    // MARK: Helpers

    /// One checkbox is chosen, and more shall follow it.
    private func picking() throws -> RuntimeStage {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(roles: [.checkBox]))
        stage.tap("B", "A")
        return stage
    }
}
