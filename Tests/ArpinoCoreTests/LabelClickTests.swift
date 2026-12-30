import Testing
@testable import ArpinoCore

/// A click key asks for the chosen control. The app then says once more whether the control is still where its label
/// says. When the pointer is there, the app is asked again, right before the button goes down.
@Suite("Clicking the control of a label")
struct LabelClickTests {
    /// The middle of the first control, which has the label A.
    private let spot = DesktopPoint(x: 185, y: 198)

    /// The moments on the way to the click. At the second look, the pointer is at the control.
    enum Moment: CaseIterable { case clickKeyIsDown, firstLook, secondLook }

    // MARK: The click

    @Test("The release of the click key clicks. The app is asked before the way there and before the press")
    func click() throws {
        let stage = stageThatHoldsTheLastLook(), window = ManualWindow()
        let found = try stage.beginQuickMode(in: window).find()
        stage.tap("A")
        stage.press("Space")
        #expect(stage.controls.checks.isEmpty)
        stage.release("Space")
        #expect(stage.controls.checks.map(\.control.candidate) == found.candidates && stage.pointer.events.isEmpty)
        try stage.confirmControl()
        #expect(stage.controls.looks.moments == [.beforeTheMove, .beforeThePress])
        #expect(stage.pointer.primitives == [.move(to: spot)])
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: spot) && stage.status == .ready)
        #expect(stage.controls.looks.moments.count == 2)
        #expect(window.checkedPoints.isEmpty, "the answer about the control says more than one about its window")
        stage.expectAtRest()
    }

    @Test("If only the pointer shall go there, the app is asked once, before it moves")
    func move() throws {
        let stage = RuntimeStage(), window = try stage.openQuickMode()
        stage.tap("A", "PageUp", "Return")
        #expect(stage.pointer.events.isEmpty)
        try stage.confirmControl()
        #expect(stage.pointer.primitives == [.move(to: spot)])
        #expect(stage.controls.looks.moments == [.beforeTheMove] && window.checkedPoints.isEmpty)
        stage.expectAtRest()
    }

    @Test("The keys choose what happens to the control", arguments: [
        ("Space", .click()), ("Return", .click()), ("Z", .click(count: 2)), ("X", .click(.middle)),
        ("N", .click(.secondary)),
        // These keys change what the confirm key does.
        ("PageUp Return", []), ("PageUp PageUp Return", .click()),
        ("PageDown Return", .click(.secondary)), ("PageDown PageDown Return", .click(.middle)),
        ("PageDown PageDown PageDown Return", .click(.back)),
        ("PageDown PageDown PageDown PageDown Return", .click(.forward)),
        ("V Return", .click(count: 2)), ("V V PageDown Return", .click(.secondary, count: 3)),
        // The other click keys always do the same.
        ("PageUp Space", .click()), ("PageDown Z", .click(count: 2)),
    ] as [(String, [PointerEffectPrimitive])])
    func action(keys: String, click: [PointerEffectPrimitive]) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        stage.tap("A")
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == [.move(to: spot)] + click)
        stage.expectAtRest()
    }

    @Test("While clicks are off, the keys choose a control and never ask for it")
    func clicksOff() throws {
        let stage = RuntimeStage(clicksAreOn: false)
        try stage.openQuickMode()
        stage.tap("A", "Space", "Return", "Z", "X")
        #expect(stage.chosenLabel == "A" && stage.controls.checks.isEmpty)
    }

    // MARK: Which press counts

    @Test("While a click key is down, Delete takes back only its click. The typed label stays, and so does a name",
          arguments: ["A", "Slash E X"], ["Space", "Return"])
    func deleteKey(typed: String, clickKey: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        for key in typed.split(separator: " ") { stage.tap(String(key)) }
        let frame = stage.frame, label = typed == "A" ? "A" : "D"
        #expect(stage.chosenLabel == label)
        stage.press(clickKey)
        stage.tap("Delete")
        stage.release(clickKey)
        #expect(stage.frame == frame && stage.controls.checks.isEmpty)
        stage.tap(clickKey)
        try stage.confirmControl()
        #expect(stage.controls.checks.count == 1 && stage.pointer.primitives.count(where: \.isRelease) == 1)
        stage.expectAtRest()
    }

    /// Those keys wait for the click, because the app can still refuse it. The release of the slash can be lost, and
    /// then nobody knows what was typed.
    @Test("As long as a click key is down, Delete takes its click back, whatever was typed since then",
          arguments: ["Space", "Return"],
          ["Slash", "Slash Slash", "Slash M E", "M", "S Slash E", "Slash M Slash", "lostRelease"])
    func deleteBehindOtherKeys(clickKey: String, typed: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("A")
        stage.press(clickKey)
        if typed == "lostRelease" {
            stage.press("Slash")
            stage.press("Slash")
        } else {
            for key in typed.split(separator: " ") { stage.tap(String(key)) }
        }
        #expect(stage.chosenLabel == "A")
        stage.tap("Delete")
        #expect(stage.release(clickKey) == .consume)
        // The label stays. But if a search has begun, that one stays open instead.
        let searches = typed != "M", label = searches ? nil : "A"
        #expect(stage.frame?.quickMode != nil && stage.chosenLabel == label && stage.controls.checks.isEmpty)
        #expect(stage.quickStatus.contains(" name without spaces") == searches)
        // The other letters come too late. They are no text, and they choose no label either.
        let frame = stage.frame
        stage.tap("S", "Space")
        #expect(stage.frame == frame && stage.controls.checks.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap(searches ? "S" : "Space")
        #expect(searches ? stage.quickStatus.contains(" s · ") : stage.controls.checks.count == 1)
    }

    /// The window is still the same, so nobody has to wait.
    @Test("Right after that Delete, a new search by name can begin, and its text counts at once")
    func searchAfterDelete() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("A")
        stage.press("Space")
        stage.tap("M", "Delete", "Slash", "E", "X")
        stage.release("Space")
        #expect(stage.quickStatus.contains("Search ex · ") && stage.chosenLabel == "D")
        #expect(stage.controls.checks.isEmpty)
    }

    /// Up to the release of Space, all of that waits for the checkbox before.
    @Test("The same is true if the click key and Delete have waited too")
    func searchAfterADeleteThatWaited() throws {
        var controls = ManualControlSearches.Controls.named
        controls.roles = [.checkBox, .checkBox, .checkBox]
        let stage = RuntimeStage()
        try stage.openQuickMode(controls)
        stage.tap("B", "A", "Space")
        stage.tap("S")
        stage.press("Space")
        stage.tap("M", "Delete")
        stage.release("Space")
        try stage.confirmControl()
        #expect(stage.chosenLabel == "S" && stage.pointer.primitives == .click(at: spot))
        stage.tap("Slash", "E", "X")
        #expect(stage.quickStatus.contains("Search ex · ") && stage.chosenLabel == "D")
        #expect(stage.controls.checks.count == 1)
    }

    /// The click is certain by then, and the mode closes with it.
    @Test("Once the button is down, the app in front gets every key, also the one that begins a search",
          arguments: ["H I", "Slash H I", "H Slash I", "Slash Slash M", "Delete Slash"], [false, true])
    func typingIntoTheApp(typed: String, searchIsBegun: Bool) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("A", "Space")
        if searchIsBegun { stage.tap("Slash", "E") }
        stage.pointer.once(.submitted, of: \.primitive.isPress) {
            for key in typed.split(separator: " ").map(String.init) {
                #expect(stage.meanwhile(.down(key)) == .passThrough, "\(key)")
                #expect(stage.meanwhile(.up(key)) == .passThrough, "\(key)")
            }
        }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: spot) && stage.status == .ready)
        stage.expectAtRest()
    }

    @Test("While a click key is down, no other key changes the click", arguments: [
        "S", "Tab", "Slash", "B", "PageUp", "V", "Z", "Return", "U",
    ])
    func otherKeys(key: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("A")
        stage.press("Space")
        let frame = stage.frame
        #expect(stage.press(key) == .consume && stage.release(key) == .consume && stage.frame == frame)
        stage.release("Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("While a click is on its way, other keys change nothing", arguments: [
        "S", "Delete", "Tab", "Slash", "B", "PageUp", "Z", "Return", "M",
    ])
    func keysDuringTheClick(key: String) throws {
        let stage = stageThatHoldsTheLastLook()
        try stage.openQuickMode(.named)
        stage.tap("A", "Space")
        let frame = stage.frame
        stage.tap(key)
        try stage.confirmControl()
        stage.tap(key)
        #expect(stage.frame == frame && stage.controls.checks.count == 2)
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: spot))
    }

    // MARK: The control says no

    @Test("If the control is not there any more, nothing is clicked. The status says why, and new labels come",
          arguments: [
        (.hasChanged, "The control changed"), (.unknown, "The app didn't answer"),
    ] as [(TargetChecks.Answer, String)])
    func refusal(answer: TargetChecks.Answer, reason: String) throws {
        let stage = RuntimeStage(), why = "Quick Mode · \(reason) · Nothing was clicked"
        let window = try stage.openQuickMode()
        stage.tap("A", "Space")
        stage.controls.checks.last?.end(answer)
        stage.settle()
        #expect(stage.labels.isEmpty && stage.status == .modeOpen)
        #expect(stage.quickStatus == "\(why) · Loading controls… · Tab to choose an area")

        // Somebody who types without looking goes on for a moment.
        stage.tap("A", "Space", "Return")
        try stage.controls.latest().find()
        #expect(stage.labels == ["A"] && stage.quickStatus.hasPrefix("\(why) · Type a label"))
        #expect(stage.controls.checks.count == 1 && stage.windows.all.count == 1)
        #expect(window.checkedPoints.isEmpty && stage.pointer.events.isEmpty)

        stage.advance(by: .milliseconds(400))
        stage.tap("A")
        #expect(stage.quickStatus.hasPrefix("Quick Mode · Typed A"))
        stage.tap("Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("The reason of a refused click stays while the page moves on, until the person presses a key")
    func reasonStays() throws {
        let stage = RuntimeStage(), why = "Quick Mode · The control changed · Nothing was clicked · "
        try stage.openQuickMode()
        stage.tap("A", "Space")
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        stage.runtime.pageMayMove()
        #expect(stage.quickStatus.hasPrefix("\(why)Loading controls…"))
        try stage.controls.latest().find()
        #expect(stage.quickStatus.hasPrefix("\(why)Type a label"))
        stage.advance(by: .milliseconds(400))
        stage.tap("PageDown")
        #expect(stage.quickStatus.hasPrefix("Quick Mode · Type a label"))
        stage.runtime.pageMayMove()
        #expect(stage.quickStatus.hasPrefix("Quick Mode · Loading controls…"))
    }

    /// The pointer opens a menu on its way, or a row shows its own buttons under it.
    @Test("If the control goes away later, that counts until the button goes down", arguments: [
        // Right after the first answer, before the second one, and right after that.
        (1, []), (2, [.move(to: DesktopPoint(x: 185, y: 198))]), (3, [.move(to: DesktopPoint(x: 185, y: 198))]),
    ] as [(Int, [PointerEffectPrimitive])])
    func goneLater(question: Int, before: [PointerEffectPrimitive]) throws {
        let stage = RuntimeStage(), questions = Locked(0)
        try stage.openQuickMode()
        stage.tap("A", "Space")
        try stage.confirmControl(isStillThere: {
            questions.update { $0 += 1; return $0 } < question
        })
        #expect(stage.pointer.primitives == before && stage.status == .modeOpen)
        #expect(stage.quickStatus.hasPrefix("Quick Mode · The control changed · Nothing was clicked · Loading"))
        // The labels are gone, and the names of the controls go with them. New ones are on their way.
        #expect(stage.labels.isEmpty && stage.controls.searches.count == 2)
        #expect(stage.controls.endedSessions == stage.controls.searches.prefix(1).map(\.session))
        stage.tap("Escape")
        stage.expectAtRest()
    }

    /// A click often makes its control go away.
    @Test("If it goes away while the button is down, the click is completed")
    func goneBeforeTheRelease() throws {
        let stage = RuntimeStage(), isThere = Locked(true)
        try stage.openQuickMode()
        stage.tap("A", "Space")
        stage.pointer.once(.preparing, of: { $0.primitive.isRelease }) { isThere.value = false }
        try stage.confirmControl(isStillThere: { isThere.value })
        #expect(stage.pointer.primitives == .click(at: spot) && stage.pointer.events.last?.isCleanup == false)
        #expect(stage.status == .ready)
        stage.expectAtRest()
    }

    /// What can end while the app answers.
    enum End: CaseIterable { case window, control, page, session }

    @Test("The last look can take a while. If something ends meanwhile, the button does not go down",
          arguments: End.allCases)
    func lastLook(end: End) throws {
        let stage = RuntimeStage(), window = try stage.openQuickMode(), isThere = Locked(true)
        stage.tap("A", "Space")
        stage.controls.looks.beforeThePress.once {
            switch end {
            case .window: window.change()
            case .control: isThere.value = false
            // The runtime leaves this to the look, because that knows whether the page has moved before or after it.
            case .page: stage.runtime.pageMayMove(); isThere.value = false
            case .session: stage.meanwhile(.down("Escape"))
            }
        }
        try stage.confirmControl(isStillThere: { isThere.value })
        #expect(stage.pointer.primitives == [.move(to: spot)])
        switch end {
        case .window: #expect(stage.status == .modeClosed(.clickCancelledByWindowChange))
        case .control: #expect(stage.quickStatus.contains("The control changed · Nothing was clicked"))
        case .page: #expect(stage.quickStatus.contains("Nothing was clicked · Loading controls"))
        case .session: #expect(stage.status == .ready)
        }
        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("If a password field gets the keyboard while the app is asked, nothing is clicked", arguments: [true, false])
    func secureTypingDuringALook(isBeforeTheWay: Bool) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        stage.tap("A", "Space")
        if isBeforeTheWay {
            stage.secureTypingIsOn.value = true
        } else {
            stage.controls.looks.beforeThePress.once { stage.secureTypingIsOn.value = true }
        }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == (isBeforeTheWay ? [] : [.move(to: spot)]))
        stage.expectAtRest()
    }

    /// An app that hangs can hold the last look up for half a second.
    @Test("Escape closes the mode at once, also while the app is asked, and the next mode need not wait",
          arguments: [true, false])
    func escapeDuringALook(isBeforeTheWay: Bool) throws {
        let stage = stageThatHoldsTheLastLook()
        try stage.openQuickMode()
        stage.tap("A", "Space")
        if !isBeforeTheWay { try stage.confirmControl() }
        stage.tap("Escape")
        #expect(stage.phase == .ready && !stage.releaseIsUnconfirmed && stage.status == .ready)
        stage.openGrid()
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.status == .modeOpen)
        let events = stage.pointer.events
        // The late answer means nothing any more.
        try stage.confirmControl()
        #expect(stage.pointer.events == events && stage.status == .modeOpen)
        stage.tap("A", "Y", "H")
        #expect(Array(stage.pointer.primitives.dropFirst(events.count)) == .click(at: DesktopPoint(x: 1384, y: 21)))
        stage.expectAtRest()
    }

    // MARK: The window has changed

    @Test("If the window has changed, nothing is clicked, even if Arpino has not heard of it yet",
          arguments: Moment.allCases)
    func changedWindow(at moment: Moment) throws {
        let stage = stageThatHoldsTheLastLook(), window = try stage.openQuickMode()
        stage.tap("A")
        stage.press("Space")
        if moment == .clickKeyIsDown { window.change() }
        stage.release("Space")
        #expect(stage.controls.checks.isEmpty == (moment == .clickKeyIsDown))
        if moment == .firstLook { window.change() }
        if moment != .clickKeyIsDown { try stage.confirmControl() }
        if moment == .secondLook {
            window.change()
            try stage.confirmControl()
        }
        #expect(stage.pointer.primitives == (moment == .secondLook ? [.move(to: spot)] : []))

        try stage.windows.latest().reportChange()
        #expect(stage.status == .modeClosed(.clickCancelledByWindowChange))
        stage.expectAtRest()
    }

    // MARK: A shortcut of another app

    @Test("A shortcut that comes before the button goes down wins: nothing is clicked, and the menu says why",
          arguments: [Moment.firstLook, .secondLook])
    func shortcut(at moment: Moment) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        stage.tap("A", "Space")
        if moment == .firstLook {
            pressShortcut(on: stage)
        } else {
            stage.controls.looks.beforeThePress.once { [self] in pressShortcut(on: stage) }
        }
        try stage.confirmControl()
        #expect(!stage.pointer.primitives.contains { $0.isPress })
        #expect(stage.statuses.filter { $0 == .modeClosed(.clickCancelledByKey) }.count == 1)
        stage.expectAtRest()
        let events = stage.pointer.events.count

        // It says nothing about the next click.
        try stage.openQuickMode()
        stage.tap("A", "Space")
        try stage.confirmControl()
        #expect(Array(stage.pointer.primitives.dropFirst(events)) == .click(at: spot))
    }

    @Test("A shortcut before the click key, or while the button is down, changes nothing", arguments: [false, true])
    func otherShortcut(buttonIsDown: Bool) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        stage.tap("A")
        if buttonIsDown {
            stage.pointer.once(.preparing, of: \.primitive.isRelease) { [self] in pressShortcut(on: stage) }
        } else {
            pressShortcut(on: stage)
        }
        stage.tap("Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: spot) && stage.status == .ready)
        #expect(stage.pointer.events.last?.isCleanup == false)
    }

    @Test("A key that types something does not stop the click, whether it has a job or not", arguments: ["1", "M", "G"])
    func plainKey(key: String) throws {
        let stage = stageThatHoldsTheLastLook()
        try stage.openQuickMode()
        stage.tap("A", "Space")
        try stage.confirmControl()
        #expect(stage.press(key) == .consume && stage.release(key) == .consume)
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: spot))
    }

    // MARK: Helpers

    /// The app answers only when the test wants it, also right before the press.
    private func stageThatHoldsTheLastLook() -> RuntimeStage {
        let stage = RuntimeStage()
        stage.controls.looks.holdLastLooks()
        return stage
    }

    /// ⌘1 goes to the app in front, down and up.
    private func pressShortcut(on stage: RuntimeStage) {
        #expect(stage.meanwhile(.down("1", [.command])) == .passThrough)
        #expect(stage.meanwhile(.up("1", [.command])) == .passThrough)
    }
}
