import Testing
@testable import ArpinoCore

/// M takes the pointer to what is chosen, and Free Mode opens there. The next key can come before anybody has seen that
/// mode. Then it still means what was chosen, so macOS and the app are asked about it once more.
@Suite("From a chosen control into Free Mode or a drag")
struct ChosenTargetTests {
    /// Where something is chosen: a label of Quick Mode, a suggestion of Guided, or a cell in the grid of a window.
    enum Choice: CaseIterable {
        case label, suggestion, cell
    }

    /// Somebody who has chosen something.
    private struct Person {
        let choice: Choice
        /// The place that the overlay marks.
        let place: DesktopPoint
        let stage: RuntimeStage
        let window = ManualWindow()
        /// Whether a click still reaches what was chosen.
        let isThere = Locked(true)

        init(_ choice: Choice, _ settings: RuntimeSettings = .steady) throws {
            self.choice = choice
            stage = RuntimeStage(settings, isGuided: choice == .suggestion)
            switch choice {
            case .label:
                try stage.openQuickMode(in: window)
                stage.tap("A")
                place = DesktopPoint(x: 185, y: 198)
            case .suggestion:
                stage.openGrid()
                stage.tap("A", "Y", "H")
                place = try stage.findButton().target
            case .cell:
                window.holdAnswers()
                try stage.openWindowGrid(in: window)
                stage.tap("A", "A")
                place = try #require(stage.frame?.markedPoint)
            }
        }

        /// macOS or the app answers the look that waits.
        func answer() {
            let isThere = isThere
            switch choice {
            case .label: stage.controls.checks.last?.confirm(isStillThere: { isThere.value })
            case .suggestion: stage.guided.checks.last?.confirm(isStillThere: { isThere.value })
            case .cell: isThere.value ? window.confirm() : window.refuse()
            }
            stage.settle()
        }

        /// Free Mode opens at the chosen place.
        func openFreeMode() {
            stage.tap("M")
            answer()
            #expect(stage.frame?.content == .freeMode && stage.pointer.primitives == [.move(to: place)])
        }

        /// The looks before the pointer goes there. Nobody asks whether the window is on top for a mere move.
        var looksBeforeTheMove: Int { choice == .cell ? 0 : 1 }

        /// How often macOS or the app was asked about the place so far.
        var looks: Int {
            switch choice {
            case .label: stage.controls.looks.moments.count
            case .suggestion: stage.guided.looks.moments.count
            case .cell: window.checkedPoints.count
            }
        }

        var placeOfTheLastLook: DesktopPoint? {
            switch choice {
            case .label: stage.controls.looks.places.last
            case .suggestion: stage.guided.looks.places.last
            case .cell: window.checkedPoints.last
            }
        }

        /// The app is asked about the control, right before the button goes down.
        var beforeTheLastLook: Hook {
            choice == .label ? stage.controls.looks.beforeThePress : stage.guided.looks.beforeThePress
        }

        var hasPressed: Bool { stage.pointer.primitives.contains { $0.isPress } }

        /// Why Free Mode closes if this key would press something else.
        func reasonIfItIsGone(for key: String) -> ClosingReason {
            choice != .cell ? .controlChanged : key == "U" ? .dragEndedByWindowChange : .clickCancelledByWindowChange
        }
    }

    // MARK: The first press

    /// The keys that press the button in Free Mode.
    static let pressingKeys = ["Space", "Return", "U"]

    @Test("The first press asks for what was chosen, also if its key was typed before Free Mode was there",
          arguments: Choice.allCases, pressingKeys)
    func firstPress(choice: Choice, key: String) throws {
        let person = try Person(choice), stage = person.stage
        stage.tap("M", key)
        #expect(stage.pointer.events.isEmpty == (choice != .cell) && !person.hasPressed)
        // Before the way of a pickup, the app is asked, too.
        for _ in 0..<3 { person.answer() }
        #expect(person.looks == 1 + person.looksBeforeTheMove * (key == "U" ? 2 : 1))
        if key == "U" {
            // The pickup ends with a short pause.
            stage.advance(by: .milliseconds(100))
            #expect(stage.pointer.heldButtons == [.primary] && stage.pointer.location == person.place)
            #expect(stage.frame?.dragPhase == "Holding the item")
        } else {
            #expect(stage.pointer.primitives == .click(at: person.place))
        }
    }

    @Test("A key that was typed before Free Mode was there clicks what was chosen, wherever the mouse has gone since",
          arguments: Choice.allCases, pressingKeys)
    func mouseMovesBeforeFreeModeOpens(choice: Choice, key: String) throws {
        let person = try Person(choice), stage = person.stage
        stage.pointer.once(.preparing, of: \.primitive.isMove) { stage.typeMeanwhile(key) }
        stage.pointer.once(.submitted, of: \.primitive.isMove) {
            stage.pointer.location = DesktopPoint(x: 700, y: 500)
        }
        stage.tap("M")
        for _ in 0..<3 { person.answer() }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.pressPlaces == [person.place] && person.placeOfTheLastLook == person.place)
    }

    @Test("If something else is there by then, nothing is pressed, and a message says why",
          arguments: Choice.allCases, pressingKeys)
    func goneBeforeThePress(choice: Choice, key: String) throws {
        let person = try Person(choice), stage = person.stage, isThere = person.isThere
        person.openFreeMode()
        stage.pointer.once(.preparing, of: \.primitive.isPress) { isThere.value = false }
        stage.tap(key)
        for _ in 0..<2 { person.answer() }
        #expect(!person.hasPressed && stage.status == .modeClosed(person.reasonIfItIsGone(for: key)))
        stage.expectAtRest()
    }

    /// A list can show another row at that place now, and it can look the same to the app. What was chosen in the grid
    /// of a window is only a place.
    @Test("If the page moves on before the button is down, no control is pressed, even if the app finds one there",
          arguments: Choice.allCases, pressingKeys)
    func pageMovesOn(choice: Choice, key: String) throws {
        for isDuringTheLook in choice == .cell ? [false] : [false, true] {
            let person = try Person(choice), stage = person.stage, runtime = stage.runtime
            person.openFreeMode()
            if isDuringTheLook {
                person.beforeTheLastLook.once { runtime.pageMayMove() }
            } else {
                stage.pointer.once(.preparing, of: \.primitive.isPress) { runtime.pageMayMove() }
            }
            stage.tap(key)
            for _ in 0..<2 { person.answer() }
            #expect(person.hasPressed == (choice == .cell))
            guard choice != .cell else { continue }
            #expect(stage.status == .modeClosed(.controlChanged))
            stage.expectAtRest()
        }
    }

    @Test("Only the first press asks. The next one means the place where the pointer is", arguments: Choice.allCases)
    func secondPress(choice: Choice) throws {
        let person = try Person(choice), stage = person.stage
        person.openFreeMode()
        stage.tap("Space")
        person.answer()
        // The click has opened a menu there.
        person.isThere.value = false
        let looks = person.looks
        stage.tap("Space")
        #expect(person.looks == looks && stage.pointer.primitives.filter { $0.isPress }.count == 2)
        #expect(stage.frame?.content == .freeMode)
    }

    // MARK: Until when the choice counts

    /// A menu can open under the pointer, and the person wants to click what they see there.
    @Test("Once the person can have seen Free Mode, a press means what is under the pointer, even if a timer is late",
          arguments: Choice.allCases, [(299, false, true), (300, false, false), (300, true, false)])
    func afterAWhile(
        choice: Choice, _ example: (milliseconds: Int, timerIsLate: Bool, isAsked: Bool)
    ) throws {
        let person = try Person(choice), stage = person.stage, time = Duration.milliseconds(example.milliseconds)
        person.openFreeMode()
        person.isThere.value = false
        if example.timerIsLate { stage.advanceWithoutTimers(by: time) } else { stage.advance(by: time) }
        stage.tap("Space")
        person.answer()
        #expect(person.hasPressed != example.isAsked)
        #expect(person.looks == person.looksBeforeTheMove + (example.isAsked ? 1 : 0))
    }

    @Test("That time begins when the overlay shows Free Mode")
    func lateOverlay() throws {
        let person = try Person(.label), stage = person.stage
        stage.tap("M")
        stage.holdFrames()
        person.answer()
        stage.advance(by: .seconds(2))
        stage.showFrames()
        stage.tap("Space")
        #expect(person.looks == 2 && stage.pointer.primitives == .click(at: person.place))
    }

    @Test("Somebody who steers, nudges or scrolls first means another place. A speed key alone changes nothing",
          arguments: [("D", false), ("J D", false), ("ArrowRight", false), ("Comma", false), ("J", true)],
          Choice.allCases)
    func otherKeyFirst(_ example: (keys: String, isAsked: Bool), choice: Choice) throws {
        let person = try Person(choice), stage = person.stage, keys = example.keys.split(separator: " ")
        person.openFreeMode()
        for key in keys { stage.press(String(key)) }
        stage.advance(by: .milliseconds(10))
        for key in keys { stage.release(String(key)) }
        stage.tap("Space")
        person.answer()
        #expect(person.hasPressed && person.looks == person.looksBeforeTheMove + (example.isAsked ? 1 : 0))
    }

    /// A step waits for the last check of its key. If the key is up by then, nothing moves.
    @Test("A key that was up again before its step has steered nowhere, so the press still asks",
          arguments: Choice.allCases, ["D", "D before Free Mode", "Comma before Free Mode"])
    func stepThatNeverCame(choice: Choice, step: String) throws {
        for key in Self.pressingKeys {
            let person = try Person(choice), stage = person.stage, isThere = person.isThere
            stage.pointer.once(.preparing, of: \.primitive.isPress) { isThere.value = false }
            if step == "D" {
                person.openFreeMode()
                stage.pointer.once(.preparing, of: \.primitive.isMove) { stage.meanwhile(.up("D")) }
                stage.press("D")
                stage.advance(by: .milliseconds(10))
                stage.tap(key)
            } else {
                stage.pointer.once(.preparing, of: \.primitive.isMove) {
                    stage.typeMeanwhile(step.hasPrefix("D") ? "D" : "Comma", key)
                }
                stage.tap("M")
            }
            for _ in 0..<3 { person.answer() }
            #expect(!person.hasPressed && stage.status == .modeClosed(person.reasonIfItIsGone(for: key)))
            stage.expectAtRest()
        }
    }

    @Test("Somebody who scrolls first means what is there now", arguments: Choice.allCases, pressingKeys)
    func scrollFirst(choice: Choice, key: String) throws {
        let person = try Person(choice), stage = person.stage
        person.openFreeMode()
        stage.runtime.pageScrolled()
        #expect(stage.frame?.content == .freeMode)
        stage.tap(key)
        stage.advance(by: .milliseconds(100))
        #expect(person.hasPressed && person.looks == person.looksBeforeTheMove)
    }

    /// It holds the name of a control and keeps an eye on a window.
    @Test("What was chosen is forgotten after that time, also without a key, and once a button is down",
          arguments: Choice.allCases)
    func forgotten(choice: Choice) throws {
        let person = try Person(choice), stage = person.stage
        person.openFreeMode()
        stage.advance(by: .milliseconds(299))
        #expect(stage.remembersTheChoice && person.window.isCurrent)
        stage.advance(by: .milliseconds(1))
        // The grid of the display, where the suggestion was, belongs to no window.
        #expect(!stage.remembersTheChoice && person.window.isCurrent == (choice == .suggestion))
        stage.tap("Escape")
        stage.expectAtRest()

        // No timer is left over from a mode that has closed before that.
        let closed = try Person(choice)
        closed.openFreeMode()
        closed.stage.tap("Escape")
        #expect(closed.stage.timers.pending.isEmpty)

        // The release of Return clicks. Only then is it certain what is there.
        let held = try Person(choice)
        held.openFreeMode()
        held.stage.press("Return")
        held.stage.advance(by: .seconds(5))
        #expect(held.stage.remembersTheChoice)
        held.stage.release("Return")
        for _ in 0..<2 { held.answer() }
        #expect(held.hasPressed && !held.stage.remembersTheChoice)

        for key in ["Space", "U"] {
            let person = try Person(choice), stage = person.stage
            person.openFreeMode()
            stage.press(key)
            if key == "U" { stage.release(key) }
            for _ in 0..<2 { person.answer() }
            #expect(stage.pointer.heldButtons == [.primary] && !stage.remembersTheChoice)
        }
    }

    @Test("Once the person has moved the mouse away, a press means whatever is under the pointer",
          arguments: Choice.allCases, pressingKeys)
    func movedMouse(choice: Choice, key: String) throws {
        // The hand can also rest on the mouse and move it a little.
        for (distance, isAsked) in [(4.0, true), (5, false)] {
            let person = try Person(choice), stage = person.stage
            person.openFreeMode()
            stage.pointer.location = DesktopPoint(x: person.place.x + distance, y: person.place.y)
            stage.tap(key)
            for _ in 0..<2 { person.answer() }
            stage.advance(by: .milliseconds(100))
            let looks = key == "U" ? person.looksBeforeTheMove + 1 : 1
            #expect(person.hasPressed && person.looks == person.looksBeforeTheMove + (isAsked ? looks : 0))
        }
    }

    @Test("The button goes down where the pointer was at the key, and just that place is asked about",
          arguments: Choice.allCases, pressingKeys)
    func mouseMovesAfterTheKey(choice: Choice, key: String) throws {
        let person = try Person(choice), stage = person.stage
        person.openFreeMode()
        let place = DesktopPoint(x: person.place.x + 3, y: person.place.y)
        stage.pointer.location = place
        stage.holdFrames()
        stage.tap(key)
        stage.pointer.location = DesktopPoint(x: 700, y: 500)
        stage.showFrames()
        for _ in 0..<2 { person.answer() }
        #expect(stage.pointer.pressPlaces == [place] && person.placeOfTheLastLook == place)
    }

    @Test("If the mouse moves away while Return is down, Return clicks where the pointer is then, and nobody is asked",
          arguments: Choice.allCases)
    func movedMouseDuringReturn(choice: Choice) throws {
        let person = try Person(choice), stage = person.stage, other = DesktopPoint(x: 700, y: 500)
        person.openFreeMode()
        stage.press("Return")
        stage.pointer.location = other
        stage.release("Return")
        #expect(person.looks == person.looksBeforeTheMove && stage.pointer.pressPlaces == [other])
        #expect(stage.pointer.primitives == [.move(to: person.place)] + .click())
    }

    // MARK: On the way to Free Mode

    @Test("If the control has changed, the pointer stays where it is, and Free Mode does not open",
          arguments: [Choice.label, .suggestion])
    func goneBeforeTheMove(choice: Choice) throws {
        let person = try Person(choice), stage = person.stage
        stage.tap("M", "Space")
        person.isThere.value = false
        person.answer()
        #expect(stage.pointer.events.isEmpty && person.looks == 1)
        if choice == .label {
            #expect(stage.quickStatus.contains("The control changed · Nothing was clicked"))
        } else {
            #expect(stage.frame?.guidance?.state == .changed)
        }
        // The next key was meant for Free Mode.
        stage.advance(by: .milliseconds(390))
        stage.tap("Space")
        #expect(stage.pointer.events.isEmpty)
    }

    @Test("The keys that come during the look count in Free Mode, also if another app comes to the front meanwhile",
          arguments: Choice.allCases, [true, false])
    func keysMeanwhile(choice: Choice, otherAppComes: Bool) throws {
        let person = try Person(choice), stage = person.stage
        stage.tap("M")
        stage.press("D")
        if otherAppComes { stage.runtime.applicationFocusChanged() }
        person.answer()
        stage.advance(by: .milliseconds(20))
        #expect(stage.pointer.moves == [0, 6, 12].map { DesktopPoint(x: person.place.x + $0, y: person.place.y) })
    }

    @Test("A shortcut or another app meanwhile does not stop the way to Free Mode, because it presses no button",
          arguments: Choice.allCases, [true, false])
    func workMeanwhile(choice: Choice, isShortcut: Bool) throws {
        let person = try Person(choice), stage = person.stage
        stage.tap("M")
        if isShortcut {
            #expect(stage.press("1", [.command]) == .passThrough && stage.release("1", [.command]) == .passThrough)
        } else {
            stage.runtime.applicationFocusChanged()
        }
        person.answer()
        #expect(stage.frame?.content == .freeMode && stage.pointer.primitives == [.move(to: person.place)])
    }

    /// Somebody types on without looking. All of that was meant for the window as it was.
    @Test("If the window changes while the pointer goes there, the mode closes, and the keys behind M press nothing",
          arguments: [Choice.label, .cell], pressingKeys)
    func windowChangesDuringTheMove(choice: Choice, key: String) throws {
        // Behind M, a key that steers was meant for the same window.
        for keys in [[key], ["D", key]] {
            let person = try Person(choice), stage = person.stage
            stage.pointer.once(.submitted, of: \.primitive.isMove) { [window = person.window] in window.change() }
            stage.tap("M")
            for key in keys { stage.tap(key) }
            for _ in 0..<3 { person.answer() }
            stage.advance(by: .milliseconds(100))
            #expect(stage.pointer.primitives == [.move(to: person.place)])
            #expect(stage.status == .modeClosed(.clickCancelledByWindowChange))
            stage.expectAtRest()
        }
    }

    // MARK: The drag key in the grid

    @Test("The drag key picks up the suggested control only if it is still there", arguments: [
        // Before the way, and before the press.
        (1, []), (2, [.move(to: ManualGuidedSearches.button.point)]), (4, nil),
    ] as [(Int, [PointerEffectPrimitive]?)])
    func pickup(goneAtQuestion number: Int, events: [PointerEffectPrimitive]?) throws {
        let person = try Person(.suggestion), stage = person.stage, questions = Locked(0)
        stage.tap("U")
        #expect(stage.pointer.events.isEmpty && person.looks == 1)
        try stage.confirmSuggestion(isStillThere: { questions.update { $0 += 1; return $0 } < number })
        guard let events else {
            #expect(stage.guided.looks.moments == [.beforeTheMove, .beforeThePress])
            stage.advance(by: .milliseconds(100))
            return #expect(stage.pointer.heldButtons == [.primary] && stage.pointer.location == person.place)
        }
        #expect(stage.pointer.primitives == events && stage.status == .modeClosed(.controlChanged))
        stage.expectAtRest()
    }

    /// In a list, the next row can be at the same place, and it can look the same to the app.
    @Test("If the person scrolls before the button is down, the drag key does not pick up what is at that place now",
          arguments: [RuntimeSettings.steady, .steadyHold], MomentOfAPickup.allCases)
    private func scrolledPickup(settings: RuntimeSettings, moment: MomentOfAPickup) throws {
        let person = try Person(.suggestion, settings), stage = person.stage, runtime = stage.runtime
        stage.press("U")
        if moment == .key { runtime.pageScrolled() }
        if settings == .steady { stage.release("U") }
        if moment == .look { runtime.pageScrolled() }
        if moment == .press {
            stage.pointer.once(.preparing, of: \.primitive.isPress) { runtime.pageScrolled() }
        }
        for _ in 0..<2 { person.answer() }
        #expect(stage.pointer.primitives == (moment == .press ? [.move(to: person.place)] : []))
        #expect(stage.status == .modeClosed(.clickCancelledByScroll))
        stage.release("U")
        stage.expectAtRest()
    }

    /// While the drag key is down, while the app is asked about the way to the item, and right before the press.
    private enum MomentOfAPickup: CaseIterable { case key, look, press }

    @Test("Escape during the look ends the pickup at once. A good answer after that moves nothing")
    func escapeDuringThePickup() throws {
        let person = try Person(.suggestion), stage = person.stage
        stage.tap("U", "Escape")
        #expect(stage.frame == nil && stage.phase == .ready)
        person.answer()
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }
}

private extension RuntimeStage {
    /// The next press still asks about what was chosen before Free Mode or before the drag.
    var remembersTheChoice: Bool {
        runtime.lock.withLock {
            guard let session = runtime.openSession else { return false }
            return session.freeMode?.chosen != nil || session.freeMode?.motion?.clickAndExit?.chosen != nil
                || session.drag?.chosen != nil || session.keyDrag?.chosen != nil
        }
    }
}
