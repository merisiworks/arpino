import Testing
@testable import ArpinoCore

/// Escape, a pause, a password field, a lost permission: each of them can come in the middle of a click or a drag. Then
/// nothing more is posted, except that a button that is down comes up again, once.
@Suite("Interrupted clicks and drags")
struct InterruptedClickTests {
    // MARK: An item is held

    @Test("Whatever ends the mode lets go of the item where it is",
          arguments: DragKind.allCases, Interruption.noticed + [.hang])
    func heldItem(kind: DragKind, interruption: Interruption) {
        let stage = kind.begin()
        let events = stage.pointer.primitives
        interruption.happens(on: stage)
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.primitives == events + [.buttonUp(.primary)])
        #expect(stage.frame == nil && stage.timers.pending.isEmpty)
        // The key that held the item has nothing more to do.
        stage.release(kind.key)
        #expect(stage.pointer.primitives.count == events.count + 1)
    }

    /// macOS does not say when a password field gets the keyboard. A key can still come before the app has noticed.
    @Test("The next key lets go of the item once a password field has the keyboard", arguments: DragKind.allCases)
    func keyBesideAPassword(kind: DragKind) {
        let stage = kind.begin()
        let events = stage.pointer.primitives
        stage.secureTypingIsOn.value = true
        stage.press("T")
        #expect(stage.pointer.primitives == events + [.buttonUp(.primary)])
        stage.expectAtRest()
    }

    @Test("While the drag key holds an item, a shortcut does not let go of it", arguments: DragKind.withDragKey)
    func shortcut(kind: DragKind) {
        let stage = kind.begin()
        let events = stage.pointer.primitives
        #expect(stage.press("1", [.command]) == .consume && stage.release("1") == .consume)
        #expect(stage.pointer.primitives == events && stage.pointer.heldButtons == [.primary])
    }

    /// They can take the item to another app.
    @Test("Command-Tab and the keys of macOS do not let go of the item", arguments: DragKind.allCases)
    func keysOfMacOS(kind: DragKind) {
        let stage = kind.begin()
        let events = stage.pointer.primitives
        #expect(stage.press("Tab", [.command]) == .passThrough && stage.release("Tab") == .passThrough)
        for key in ["MissionControl", "Launchpad", "Spotlight", "Dictation", "Focus"] {
            #expect(stage.press(key) == .passThrough && stage.release(key) == .passThrough)
        }
        #expect(stage.pointer.primitives == events && stage.pointer.heldButtons == [.primary])
    }

    @Test("Command-Tab takes the pickup back while the pointer is still on its way to the item")
    func appSwitcherBeforeThePickup() {
        let stage = ClickStep.moveToItem.make { $0.meanwhile(.down("Tab", [.command])) }
        #expect(stage.pointer.primitives == ClickStep.pickup.eventsBefore)
        #expect(stage.frame == nil && stage.status == .modeClosed(.clickCancelledByKey))
    }

    @Test("The time limit of Free Mode also ends a drag with a button key")
    func timeLimit() {
        let stage = DragKind.buttonKey.begin()
        stage.advance(by: .milliseconds(9_999))
        #expect(stage.pointer.heldButtons == [.primary])
        stage.advance(by: .milliseconds(1))
        #expect(stage.pointer.primitives == .click())
        stage.expectAtRest()
    }

    @Test("The steps of a drag are no sign of life: if the main thread hangs, the item is let go")
    func hangDuringADrag() {
        let stage = DragKind.buttonKey.begin()
        stage.press("D")
        stage.mainThreadHangs.value = true
        stage.advance(by: .seconds(2))
        // The main thread must report once a second, and there is a step every 10 ms.
        #expect((1...110).contains(stage.pointer.moves.count))
        #expect(stage.pointer.primitives.last == .buttonUp(.primary))
        #expect(stage.status == .unavailable(.runtimeHeartbeatStalled) && stage.phase == .unavailable)
    }

    @Test("Without the permission, the next key lets go of the item and goes to the front app")
    func permissionIsGone() {
        let stage = DragKind.toggle.begin()
        let events = stage.pointer.primitives
        stage.hasPermission.value = false
        #expect(stage.press("A") == .passThrough)
        #expect(stage.pointer.primitives == events + [.buttonUp(.primary)])
        // Even if the permission is back before the app has noticed, the drag key drops nothing a second time.
        stage.hasPermission.value = true
        stage.tap("U")
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.primitives == events + [.buttonUp(.primary)])
    }

    @Test("If the runtime goes away, the button comes up, and no old timer does anything")
    func runtimeGoesAway() throws {
        var stage: RuntimeStage? = DragKind.buttonKey.begin()
        stage?.press("D")
        let (pointer, kernel, timers) = try #require(stage.map { ($0.pointer, $0.kernel, $0.timers) })
        weak let runtime = stage?.runtime
        stage = nil
        #expect(runtime == nil)
        kernel.drainPointerOutputForTests()
        #expect(pointer.primitives == .click())
        while timers.nextDue != nil { timers.fireNextDue() }
        kernel.drainPointerOutputForTests()
        #expect(pointer.primitives == .click())
    }

    // MARK: An event is on its way

    @Test("If the mode ends before the last check of an event, the event is not posted",
          arguments: ClickStep.allCases, Interruption.allCases)
    func beforeTheCheck(step: ClickStep, interruption: Interruption) {
        let stage = step.make(at: .preparing) { interruption.happens(on: $0) }
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.primitives == step.eventsBefore.withRelease)
        interruption.expectClosed(stage)
    }

    @Test("If the mode ends after macOS has got an event, only a release follows",
          arguments: ClickStep.allCases, Interruption.allCases)
    func afterTheEvent(step: ClickStep, interruption: Interruption) {
        let stage = step.make(at: .posted) { interruption.happens(on: $0) }
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.primitives == step.eventsThrough.withRelease)
        interruption.expectClosed(stage)
    }

    @Test("The release does not wait until macOS has confirmed the press",
          arguments: [ClickStep.firstPress, .pressOfReturn, .press, .pickup])
    func beforeTheConfirmation(step: ClickStep) {
        let stage = step.make(at: .submitted) { stage in
            stage.runtime.setPaused(true)
            stage.kernel.pointerCleanupQueue.sync {}
            #expect(stage.pointer.heldButtons.isEmpty)
        }
        #expect(stage.pointer.primitives == step.eventsThrough.withRelease && stage.status == .paused)
    }

    @Test("Nothing moves if the mode ends while macOS is asked where the pointer is", arguments: Interruption.allCases)
    func duringThePointerRead(interruption: Interruption) {
        let stage = DragKind.buttonKey.begin()
        stage.press("D")
        stage.beforePointerRead.once { interruption.happens(on: stage) }
        stage.advance(by: .seconds(1))
        #expect(stage.beforePointerRead.runs == 1 && stage.pointer.primitives == .click())
        interruption.expectClosed(stage)
    }

    @Test("Escape hides the overlay at once, although an event is still on its way",
          arguments: ClickStep.allCases, [FakePointer.Moment.preparing, .posted])
    func escapeHidesAtOnce(step: ClickStep, moment: FakePointer.Moment) {
        let frames = Locked(0)
        let stage = step.make(at: moment) { stage in
            #expect(stage.frame != nil)
            stage.meanwhile(.down("Escape"))
            #expect(stage.frame == nil)
            frames.value = stage.screen.frames.count
        }
        #expect(stage.frame == nil && stage.screen.frames.count == frames.value)
    }

    @Test("An answer that comes after the end of the mode changes nothing", arguments: Interruption.noticed)
    func lateAnswer(interruption: Interruption) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("U", "A", "Y", "H")
        let answer = stage.kernel.holdPointerAcknowledgementsForTests()
        stage.runtime.tap("U")
        // The pointer is at the item now, and the runtime does not know it yet.
        stage.kernel.pointerOutputQueue.sync {}
        #expect(stage.pointer.primitives == [.move(to: DesktopPoint(x: 1384, y: 21))])
        interruption.happens(on: stage)
        let frames = stage.screen.frames.count
        answer()
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.events.count == 1)
        #expect(stage.frame == nil && stage.screen.frames.count == frames)
    }

    // MARK: A click waits

    /// A click or a pickup that waits until the overlay shows its spot or its button.
    enum WaitingClick: CaseIterable {
        case lastLetter, returnKey, heldButtonKey, tappedButtonKey, dragKeyInTheGrid, dragKeyInFreeMode

        func begin() -> RuntimeStage {
            let stage = RuntimeStage()
            switch self {
            case .lastLetter, .dragKeyInTheGrid: stage.openGrid()
            case .returnKey, .heldButtonKey, .tappedButtonKey, .dragKeyInFreeMode: stage.openFreeMode()
            }
            if self == .dragKeyInTheGrid { stage.tap("U", "A", "Y", "H") }
            if self == .lastLetter { stage.tap("A", "Y") }
            stage.holdFrames()
            switch self {
            case .lastLetter: stage.tap("H")
            case .returnKey: stage.tap("Return")
            case .heldButtonKey: stage.press("Space")
            case .tappedButtonKey: stage.tap("Space")
            case .dragKeyInTheGrid, .dragKeyInFreeMode: stage.tap("U")
            }
            return stage
        }
    }

    @Test("A click or a pickup that still waits for the overlay is never made",
          arguments: WaitingClick.allCases, Interruption.allCases)
    func beforeTheFrame(click: WaitingClick, interruption: Interruption) {
        let stage = click.begin()
        interruption.happens(on: stage)
        stage.showFrames()
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.events.isEmpty && stage.frame == nil)
    }

    @Test("The next mode does not get a click that waited in the one before")
    func clickOfTheModeBefore() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.pointer.once(.preparing) {
            // The click of Space has to wait for the end of this move.
            stage.meanwhile(.up("D"))
            stage.runtime.tap("Space")
            stage.runtime.setPaused(true)
            stage.runtime.setPaused(false)
            stage.runtime.openFreeMode()
            stage.runtime.tap("R")
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == .click(.secondary) && stage.frame?.content == .freeMode)
    }

    // MARK: Shortcuts

    @Test("A shortcut takes back a button key whose button is not down yet, and the menu says so")
    func shortcutBeforeThePress() {
        let stage = WaitingClick.heldButtonKey.begin()
        #expect(stage.press("1", [.command]) == .passThrough)
        stage.release("1", [.command])
        stage.showFrames()
        #expect(stage.pointer.events.isEmpty)
        #expect(stage.status == .modeClosed(.clickCancelledByKey))
        #expect(stage.release("Space") == .consume)
        stage.expectAtRest()
    }

    @Test("A shortcut before the button key, or after its button went down, changes nothing", arguments: [true, false])
    func shortcutAtAnotherTime(beforeTheKey: Bool) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        if !beforeTheKey { stage.press("Space") }
        #expect(stage.press("1", [.command]) == .passThrough)
        #expect(stage.release("1", [.command]) == .passThrough)
        if beforeTheKey { stage.press("Space") }
        stage.release("Space")
        #expect(stage.pointer.primitives == .click() && stage.frame?.content == .freeMode)
    }

    @Test("If Command-Tab comes right after a button key, the click is whole, and Free Mode closes")
    func appSwitcherBeforeTheRelease() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.once(.preparing, of: { $0.primitive.isRelease }) { stage.meanwhile(.down("Tab", [.command])) }
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click() && stage.frame == nil && stage.status == .ready)
    }

    @Test("Escape during a double click leaves the first click whole and stops the second")
    func escapeDuringADoubleClick() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.pointer.once(.preparing, of: { $0.primitive.isRelease }) {
            #expect(stage.meanwhile(.down("Escape")) == .consume)
        }
        stage.tap("A", "Z")
        let click = [PointerEffectPrimitive].click(at: DesktopPoint(x: 720, y: 28))
        #expect(stage.pointer.primitives == click)
        // Something was clicked, so the menu does not say that nothing was.
        #expect(stage.status == .ready && !stage.statuses.contains(.modeClosed(.clickCancelledByKey)))
        #expect(stage.release("Escape") == .consume)
        stage.expectAtRest()

        stage.openGrid()
        stage.tap("A", "Space")
        #expect(stage.pointer.primitives == click + click)
    }

    @Test("A shortcut between the two clicks of a double click stops nothing")
    func shortcutDuringADoubleClick() {
        let stage = ClickStep.secondPress.make(at: .preparing) { $0.meanwhile(.down("1", [.command])) }
        #expect(stage.pointer.primitives == .click(count: 2, at: DesktopPoint(x: 720, y: 28)))
        #expect(stage.status == .ready)
    }

    // MARK: Another app comes to the front, or the page scrolls

    /// After each of these, something else can be where the click would go.
    static let changesOfThePlace = [Work.otherApp, .scroll]

    @Test("A click or a pickup that waits does not go to something else that comes to its place. The menu says so",
          arguments: WaitingClick.allCases, changesOfThePlace)
    func changeBeforeTheFrame(click: WaitingClick, change: Work) {
        let stage = click.begin()
        change.happens(on: stage)
        #expect(stage.frame == nil && stage.status == change.reason)
        stage.showFrames()
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    @Test("Once the button is on its way, the change can come from the click itself. The click or the drag goes on",
          arguments: ClickStep.allCases.filter { ![.moveToSpot, .moveToItem].contains($0) },
          [FakePointer.Moment.checked, .posted, .submitted])
    func changeAfterThePress(step: ClickStep, moment: FakePointer.Moment) {
        for change in Self.changesOfThePlace {
            let stage = step.make(at: moment) { change.happensMeanwhile(on: $0) }
            #expect(stage.pointer.primitives == step.make().pointer.primitives, "\(change)")
            #expect(!stage.statuses.contains(change.reason), "\(change)")
        }
    }

    @Test("An item that is held can go to any app, and to another part of a page",
          arguments: DragKind.allCases, changesOfThePlace)
    func changeDuringADrag(kind: DragKind, change: Work) {
        let stage = kind.begin(), events = stage.pointer.events
        stage.advance(by: .seconds(2))
        change.happens(on: stage)
        #expect(stage.pointer.events == events && stage.pointer.heldButtons == [.primary])
        #expect(stage.status == .modeOpen)
    }

    @Test("Without a click that waits, the mode stays open",
          arguments: [[], ["A"], ["A", "Y"], ["M"], ["U", "A"]], changesOfThePlace)
    func changeWithoutAClick(keys: [String], change: Work) {
        let stage = RuntimeStage()
        stage.openGrid()
        for key in keys { stage.tap(key) }
        let frame = stage.frame
        change.happens(on: stage)
        #expect(frame != nil && stage.frame == frame)
    }

    /// The grid keys can be typed again after that, and the next click is as good as any other.
    @Test("After such a click, the same keys click")
    func again() {
        let stage = RuntimeStage()
        for isScrolling in [true, false] {
            stage.openGrid()
            stage.tap("A", "Y")
            stage.press("H")
            if isScrolling { Work.scroll.happens(on: stage) }
            stage.release("H")
            #expect(stage.pointer.events.isEmpty == isScrolling && stage.frame == nil)
            stage.advance(by: .milliseconds(400))
        }
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 1384, y: 21)))
    }

    @Test("On the way that an arrow key has sent the pointer, a click that waits is taken back too",
          arguments: ["Space", "Return"])
    func scrollOnTheWay(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.pointer.once(.preparing) {
            stage.typeMeanwhile(key)
            stage.runtime.pageScrolled()
        }
        stage.tap("ArrowRight")
        #expect(!stage.pointer.primitives.contains { $0.isPress } && stage.statuses.contains(Work.scroll.reason))
        stage.expectAtRest()
    }

    /// `FrontAppChanges` does not report an app that a click has brought to the front.
    @Test("A click that is done does not protect the next one, however soon another app comes to the front")
    func appChangeAfterAClick() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A", "Y", "H")
        let first = stage.pointer.primitives
        stage.holdFrames()
        stage.tap("S", "D", "F")
        stage.runtime.applicationFocusChanged()
        stage.showFrames()
        #expect(first.count == 3 && stage.pointer.primitives == first)
        #expect(stage.status == .modeClosed(.clickCancelledByAppChange))
    }

    // MARK: The person does something else first

    /// A key is down whose release clicks or picks up an item.
    enum HeldKey: CaseIterable {
        case clickKey, confirmKey, lastLetter, suggestedControl, repeatKey, returnInFreeMode, dragKey

        func begin() throws -> (stage: RuntimeStage, key: String) {
            let stage = RuntimeStage(isGuided: self == .suggestedControl)
            stage.openGrid()
            switch self {
            case .clickKey, .confirmKey: stage.tap("A")
            case .lastLetter: stage.tap("A", "Y")
            case .suggestedControl:
                stage.tap("A", "Y", "H")
                try stage.findButton()
            case .repeatKey: stage.tap("B", "A", "Space")
            case .returnInFreeMode: stage.tap("M")
            case .dragKey: stage.tap("U", "A", "Y", "H")
            }
            let key = switch self {
            case .clickKey, .suggestedControl: "Space"
            case .confirmKey, .returnInFreeMode: "Return"
            case .lastLetter: "H"
            case .repeatKey: "Tab"
            case .dragKey: "U"
            }
            stage.press(key)
            return (stage, key)
        }
    }

    /// How the runtime learns that the person works in an app again, or that they look for another place.
    enum Work: CaseIterable {
        case shortcut, otherKey, spotlight, otherApp, scroll

        func happens(on stage: RuntimeStage) {
            happensMeanwhile(on: stage)
            stage.settle()
        }

        func happensMeanwhile(on stage: RuntimeStage) {
            switch self {
            // One of the few that also leave Arpino during a drag.
            case .shortcut: #expect(stage.meanwhile(.down("ArrowRight", [.command])) == .passThrough)
            case .otherKey: #expect(stage.meanwhile(.down("MissionControl")) == .passThrough)
            case .spotlight: #expect(stage.meanwhile(.down("Spotlight")) == .passThrough)
            case .otherApp: stage.runtime.applicationFocusChanged()
            case .scroll: stage.runtime.pageScrolled()
            }
        }

        var isAKey: Bool { [.shortcut, .otherKey, .spotlight].contains(self) }

        var reason: RuntimeStatus {
            switch self {
            case .shortcut, .otherKey, .spotlight: .modeClosed(.clickCancelledByKey)
            case .otherApp: .modeClosed(.clickCancelledByAppChange)
            case .scroll: .modeClosed(.clickCancelledByScroll)
            }
        }
    }

    @Test("A key that is still down no longer clicks once the person does something else. Its mode closes",
          arguments: HeldKey.allCases, Work.allCases)
    func workBeforeTheRelease(key: HeldKey, work: Work) throws {
        let (stage, name) = try key.begin(), events = stage.pointer.events
        work.happens(on: stage)
        #expect(stage.pointer.events == events && stage.guided.checks.isEmpty)
        if key == .suggestedControl, work == .scroll {
            // Guided can search again, so the grid stays open.
            #expect(stage.frame?.guidance?.state == .changed && stage.status == .modeOpen)
            stage.release(name)
            return #expect(stage.pointer.events == events && stage.guided.checks.isEmpty)
        }
        #expect(stage.frame == nil && stage.release(name) == .consume)
        // For a key of the person, there is no message: the key itself has ended the mode.
        #expect(stage.status == (work.isAKey ? .ready : work.reason))
        stage.expectAtRest()
    }

    @Test("The same is true for a click that waits for the overlay. The menu says why nothing was clicked",
          arguments: WaitingClick.allCases, Work.allCases)
    func workBeforeTheFrame(click: WaitingClick, work: Work) {
        let stage = click.begin()
        work.happens(on: stage)
        stage.showFrames()
        #expect(stage.pointer.events.isEmpty && stage.statuses.contains(work.reason))
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.events.isEmpty && stage.frame == nil)
    }

    @Test("It is also true right before the button goes down",
          arguments: [ClickStep.moveToSpot, .firstPress, .pressOfReturn, .press, .moveToItem, .pickup], Work.allCases)
    func workBeforeThePress(step: ClickStep, work: Work) {
        let stage = step.make(at: .preparing) { work.happensMeanwhile(on: $0) }
        #expect(stage.pointer.primitives == step.eventsBefore && stage.frame == nil)
        #expect(stage.statuses.contains(work.reason))
    }

    /// Keys whose click has to wait, because another click or the way to a place comes first.
    enum WaitingKeys: CaseIterable {
        case clickInFreeMode, pickupInFreeMode, clickAndClose, nextClick, windowGrid

        func begin() throws -> RuntimeStage {
            let stage = RuntimeStage()
            stage.openGrid()
            switch self {
            case .clickInFreeMode, .pickupInFreeMode, .clickAndClose:
                stage.tap("A")
                stage.holdFrames()
                stage.tap("M", self == .clickInFreeMode ? "Space" : self == .pickupInFreeMode ? "U" : "Return")
            case .nextClick:
                stage.tap("B")
                stage.holdFrames()
                stage.tap("A", "Space", "S", "Space")
            case .windowGrid:
                stage.openGrid()
                stage.tap("A", "Space")
            }
            return stage
        }

        func goOn(_ stage: RuntimeStage) throws {
            if self == .windowGrid { try stage.windows.latest().find() }
            stage.showFrames()
            stage.advance(by: .milliseconds(100))
        }
    }

    @Test("Keys that wait keep their order: a click among them does not come after the person has done something else",
          arguments: WaitingKeys.allCases, Work.allCases)
    func workAfterWaitingKeys(keys: WaitingKeys, work: Work) throws {
        let undisturbed = try keys.begin()
        try keys.goOn(undisturbed)
        #expect(undisturbed.pointer.primitives.contains { $0.isPress })

        let stage = try keys.begin()
        work.happens(on: stage)
        try keys.goOn(stage)
        #expect(!stage.pointer.primitives.contains { $0.isPress } && stage.pointer.heldButtons.isEmpty)
        switch (keys, work) {
        // The window that was found can be another one. So the grid opens there, and nothing is chosen.
        case (.windowGrid, .otherApp): #expect(stage.status == .modeOpen && stage.frame?.stage == .fullGrid)
        // The grid has not opened yet, and now it does not open at all.
        case (.windowGrid, .spotlight): #expect(stage.status == .ready && stage.frame == nil)
        default: #expect(stage.frame == nil && stage.statuses.contains(work.reason))
        }
    }

    // MARK: Afterwards

    @Test("Resume does not bring back what a pause has ended", arguments: ClickStep.allCases)
    func resume(step: ClickStep) {
        let stage = step.make(at: .posted) {
            $0.runtime.setPaused(true)
            $0.runtime.setPaused(false)
        }
        #expect(stage.frame == nil && stage.phase == .ready)
        #expect(stage.press("R") == .passThrough)
        #expect(stage.pointer.primitives == step.eventsThrough.withRelease)
    }
}

// MARK: Interruptions

extension InterruptedClickTests {
    /// Everything that can end a click or a drag.
    enum Interruption: CaseIterable {
        case escape, mouseClick, secureTyping, pause, keyRecording, quit, newSettings, otherDisplays
        case lostPermission, lockedScreen, brokenKeyStream
        /// Nobody tells the runtime, but the kernel sees that the app no longer reports.
        case hang
        /// As `secureTyping` and `lostPermission`, but nobody has told the runtime yet.
        case unnoticedSecureTyping, unnoticedLostPermission

        /// Those that the runtime hears of at once.
        static let noticed = allCases.filter {
            ![.hang, .unnoticedSecureTyping, .unnoticedLostPermission].contains($0)
        }

        func happens(on stage: RuntimeStage) {
            let runtime = stage.runtime
            switch self {
            case .escape: stage.meanwhile(.down("Escape"))
            case .mouseClick: runtime.mouseButtonPressed()
            case .secureTyping:
                stage.secureTypingIsOn.value = true
                runtime.protectedInputDidBegin()
            case .pause: runtime.setPaused(true)
            case .keyRecording: runtime.setKeyRecording(true)
            case .quit: runtime.prepareForTermination { _ in }
            case .newSettings: runtime.replaceEnvironment(stage.environment.with(\.configurationGeneration, 8))
            case .otherDisplays: runtime.replaceEnvironment(stage.environment.with(\.displaySnapshot, .twoDisplays))
            case .lostPermission:
                stage.hasPermission.value = false
                runtime.handleSafetyFailure(.permissionLost)
            case .lockedScreen: runtime.handleSafetyFailure(.systemSessionUnavailable)
            case .brokenKeyStream: runtime.inputStreamDisconnected()
            case .hang:
                stage.mainThreadHangs.value = true
                stage.clock.update { $0 += Duration.seconds(1).nanoseconds }
            case .unnoticedSecureTyping: stage.secureTypingIsOn.value = true
            case .unnoticedLostPermission: stage.hasPermission.value = false
            }
        }

        func expectClosed(_ stage: RuntimeStage, sourceLocation: SourceLocation = #_sourceLocation) {
            // A release does not ask for a password field. After it, the mode stays open until the app notices one.
            if self == .unnoticedSecureTyping { stage.runtime.protectedInputDidBegin() }
            #expect(stage.frame == nil && stage.timers.pending.isEmpty, sourceLocation: sourceLocation)
        }
    }
}
