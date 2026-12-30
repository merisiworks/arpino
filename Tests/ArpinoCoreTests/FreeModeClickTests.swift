import Testing
@testable import ArpinoCore

/// The keys that click in Free Mode, as long as the pointer stays where it is. If it moves while a button key is down,
/// that is a drag: see `ButtonDragTests`.
@Suite("Clicks in Free Mode")
struct FreeModeClickTests {
    // MARK: The button keys

    @Test("A button key presses its button when it goes down and lets go when it comes up",
          arguments: ButtonKey.allCases)
    func buttonKey(key: ButtonKey) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        #expect(stage.press(key.rawValue) == .consume)
        #expect(stage.pointer.primitives == [.buttonDown(key.button)])
        #expect(stage.release(key.rawValue) == .consume)
        #expect(stage.pointer.primitives == .click(key.button))

        #expect(stage.frame?.content == .freeMode)
        stage.tap(key.rawValue)
        #expect(stage.pointer.primitives == .click(key.button) + .click(key.button))
    }

    @Test("The buttons can have other keys", arguments: [
        ("Y", PointerButton.primary), ("T", .secondary), ("H", .middle), ("P", .back), ("O", .forward),
    ])
    func ownButtonKey(key: String, button: PointerButton) throws {
        let stage = RuntimeStage(try .testing([FreeModeJob.button(button).settingsPlace: .string(key)]))
        stage.openFreeMode()
        stage.tap(key)
        #expect(stage.pointer.primitives == .click(button) && stage.frame?.content == .freeMode)
    }

    @Test("A button key that stays down presses its button only once")
    func heldButtonKey() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("Space")
        #expect(stage.send(.repeated("Space")) == .consume)
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])
    }

    /// The hand can still be on a mouse or a trackball that moves, and the overlay can be late.
    @Test("A key clicks where the pointer was when it went down, or for Return when it came up",
          arguments: ["Space", "R", "Return"])
    func pointerMovesOn(key: String) {
        let stage = RuntimeStage(), place = DesktopPoint(x: 100, y: 100)
        for isLate in [false, true] {
            stage.openFreeMode()
            stage.pointer.location = place
            stage.pointer.once(.preparing) { stage.pointer.location = DesktopPoint(x: 300, y: 200) }
            if isLate { stage.holdFrames() }
            if key == "Return" { stage.tap(key) } else { stage.press(key) }
            if isLate {
                stage.pointer.location = DesktopPoint(x: 200, y: 200)
                stage.showFrames()
            }
            #expect(stage.pointer.pressPlaces.last == place && stage.pointer.location == place)
            if key != "Return" { stage.release(key) }
            stage.tap("Escape")
        }
        #expect(stage.pointer.pressPlaces.count == 2 && stage.pointer.moves.isEmpty)
    }

    @Test("While one button is down, the key of another button does nothing")
    func secondButtonKey() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("Space")
        #expect(stage.press("R") == .consume)
        #expect(stage.send(.repeated("R")) == .consume)
        #expect(stage.release("R") == .consume)
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])
        stage.release("Space")
        #expect(stage.pointer.primitives == .click())
    }

    @Test("While clicks are off, neither the button keys nor Return click", arguments: ["Space", "R", "Return"])
    func clicksOff(key: String) {
        let stage = RuntimeStage(clicksAreOn: false)
        stage.openFreeMode()
        #expect(stage.press(key) == .consume)
        #expect(stage.release(key) == .consume)
        #expect(stage.pointer.events.isEmpty && stage.pointer.requests.isEmpty)
        #expect(stage.frame?.content == .freeMode)
    }

    // MARK: The overlay shows the button first

    @Test("A quick tap clicks as soon as the overlay shows the button")
    func quickTap() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Q")
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(.back) && stage.frame?.content == .freeMode)
    }

    @Test("The release of the key acts at once, even if the overlay is late", arguments: ["Space", "Return"])
    func releaseBeforeTheFrame(key: String) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press(key)
        stage.holdFrames()
        stage.release(key)
        #expect(stage.pointer.primitives == .click())
    }

    // MARK: Fast taps. `FastTypingTests` compares whole sequences.

    @Test("Of two quick taps, the second one clicks too, and the front app gets neither", arguments: ButtonKey.allCases)
    func secondTap(key: ButtonKey) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Space")
        #expect(stage.press(key.rawValue) == .consume && stage.release(key.rawValue) == .consume)
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click() + .click(key.button) && stage.frame?.content == .freeMode)
    }

    /// A macro types without any pause.
    @Test("The second tap also clicks if its key goes down before the first release has counted")
    func tapBehindItsOwnRelease() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A")
        stage.pointer.once(.preparing) {
            // The pointer still goes to the row.
            stage.typeMeanwhile("Space")
            stage.screen.once(before: { $0.freeMode?.keys.heldButton != nil }) { stage.typeMeanwhile("Space") }
        }
        stage.tap("M")
        #expect(stage.pointer.primitives.dropFirst() == (.click() + .click())[...])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("If the key of the second press stays down, that press begins a drag as always", arguments: ["Space", "R"])
    func secondPressDrags(key: String) {
        let stage = RuntimeStage(.steady), button = key == "R" ? PointerButton.secondary : .primary
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.posted, of: \.primitive.isRelease) {
            #expect(stage.meanwhile(.down(key)) == .consume && stage.meanwhile(.repeated(key)) == .consume)
        }
        stage.release("Space")
        #expect(stage.pointer.primitives == .click() + [.buttonDown(button)])
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.release(key)
        #expect(stage.pointer.primitives.suffix(2) == [.move(to: DesktopPoint(x: 106, y: 100)), .buttonUp(button)])
    }

    /// What closes Free Mode while a second tap waits.
    enum EndOfTheMode: CaseIterable {
        case escape, shortcut, mouse, refusedClick

        func happens(on stage: RuntimeStage) {
            switch self {
            case .escape: stage.meanwhile(.down("Escape"))
            case .shortcut: stage.meanwhile(.down("C", [.command]))
            case .mouse: stage.runtime.mouseButtonPressed()
            case .refusedClick: stage.pointer.decide { $0.isCleanup ? .arrives : .isRefused }
            }
        }
    }

    @Test("If Free Mode closes meanwhile, the taps that wait click nothing, also not in the next Free Mode",
          arguments: EndOfTheMode.allCases)
    func interruptedTaps(end: EndOfTheMode) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.once(.preparing) {
            stage.meanwhile(.up("Space"))
            stage.runtime.tap("Space", "R")
            end.happens(on: stage)
        }
        stage.press("Space")
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
        stage.pointer.decide { _ in .arrives }
        stage.openFreeMode()
        #expect(stage.pointer.events.isEmpty && stage.frame?.content == .freeMode)
    }

    @Test("A press that waits clicks nothing if macOS hides its release")
    func hiddenRelease() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.posted, of: \.primitive.isRelease) {
            stage.meanwhile(.down("R"))
            stage.hideRelease(of: "R")
        }
        stage.release("Space")
        stage.advance(by: .milliseconds(80))
        #expect(stage.pointer.primitives == .click())
        stage.expectAtRest()
    }

    @Test("A drag with the drag key can begin right after a click. The keys that steer it wait too")
    func dragKeyAfterAClick() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.posted, of: \.primitive.isRelease) {
            stage.runtime.tap("U")
            stage.meanwhile(.down("D"))
        }
        stage.release("Space")
        #expect(stage.pointer.heldButtons == [.primary])
        // The item goes back to its place first.
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.location == DesktopPoint(x: 100, y: 100))
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 106, y: 100))
        stage.tap("U")
        #expect(stage.pointer.heldButtons.isEmpty)
        stage.expectAtRest()
    }

    // MARK: A step is on its way

    /// Where a step of a key is when the key comes up and a click follows. An event after its last check still arrives.
    enum StepOnItsWay: CaseIterable {
        case readOfThePointer, moveWaits, moveIsPosted, scrollWaits, scrollIsPosted

        var key: String { self == .scrollWaits || self == .scrollIsPosted ? "Slash" : "D" }
        var events: [PointerEffectPrimitive] {
            // The press of Slash scrolls three lines at once.
            let lines = PointerEffectPrimitive.lineScroll(PointerLineScrollDelta(horizontal: -3, vertical: 0))
            return switch self {
            case .readOfThePointer, .moveWaits: []
            case .moveIsPosted: [.move(to: DesktopPoint(x: 106, y: 100))]
            case .scrollWaits: [lines]
            case .scrollIsPosted: [lines, .scroll(PointerPixelScrollDelta(horizontal: -6, vertical: 0))]
            }
        }

        func once(on stage: RuntimeStage, _ action: @escaping @Sendable () -> Void) {
            switch self {
            case .readOfThePointer: stage.beforePointerRead.once(action)
            case .moveWaits, .scrollWaits: stage.pointer.once(.preparing, action)
            case .moveIsPosted, .scrollIsPosted: stage.pointer.once(.posted, action)
            }
        }
    }

    @Test("A click waits for the end of the step before it", arguments: StepOnItsWay.allCases)
    func clickDuringAStep(step: StepOnItsWay) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press(step.key)
        step.once(on: stage) {
            let events = stage.pointer.events
            stage.meanwhile(.up(step.key))
            stage.runtime.tap("Space")
            #expect(stage.pointer.events == events)
        }
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.primitives == step.events + .click())
        #expect(stage.frame?.content == .freeMode)
    }

    // MARK: Time

    @Test("A click keeps Free Mode open for another ten seconds")
    func clickRenewsTheLimit() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.advance(by: .seconds(9))
        stage.press("Space")
        stage.advance(by: .milliseconds(500))
        stage.release("Space")
        stage.advance(by: .milliseconds(9_999))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        stage.expectAtRest()
    }

    @Test("Nothing is pressed after the time limit, even if no timer has noticed it yet", arguments: [
        "Space", "Return",
    ])
    func clickAfterTheLimit(key: String) throws {
        // Shorter than the second in which the main thread must report. Otherwise that would stop the click.
        let stage = RuntimeStage(try .testing(["freeMode.closeAfterSeconds": 0.1]))
        stage.openFreeMode()
        stage.pointer.once(.preparing) { stage.clock.update { $0 += Duration.milliseconds(100).nanoseconds } }
        stage.tap(key)
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    // MARK: Return

    @Test("Return clicks when it is let go, and Free Mode closes")
    func clickAndExit() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        #expect(stage.press("Return") == .consume)
        #expect(stage.send(.repeated("Return")) == .consume)
        #expect(stage.pointer.events.isEmpty)
        #expect(stage.release("Return") == .consume)
        #expect(stage.pointer.primitives == .click())
        // The person can type in the field that was clicked.
        #expect(stage.press("A") == .passThrough)
        #expect(stage.release("A") == .passThrough)
        stage.expectAtRest()
    }

    @Test("The click of Return waits for the overlay, too")
    func clickAndExitWaitsForTheOverlay() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Return")
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click())
        stage.expectAtRest()
    }

    /// The person does something else than what Free Mode is for.
    enum Interruption: CaseIterable {
        case escape, keyOfTheApp, shortcut, mouseClick, mouseWheel

        func happen(on stage: RuntimeStage) {
            switch self {
            case .escape: #expect(stage.press("Escape") == .consume)
            case .keyOfTheApp: #expect(stage.press("1") == .passThrough)
            case .shortcut: #expect(stage.press("C", [.command]) == .passThrough)
            case .mouseClick: stage.runtime.mouseButtonPressed()
            case .mouseWheel: stage.runtime.pageScrolled()
            }
        }
    }

    @Test("Escape, a key for the app, the mouse and its wheel take the click of Return back until its button is down",
          arguments: Interruption.allCases, [false, true])
    func interruptedReturn(interruption: Interruption, isUp: Bool) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.holdFrames()
        stage.press("Return")
        if isUp { stage.release("Return") }
        interruption.happen(on: stage)
        if !isUp { #expect(stage.release("Return") == .consume) }
        stage.showFrames()
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    @Test("Once Return is up, no key that has a job in Free Mode takes its click back or changes it",
          arguments: ["Return", "D", "J", "Slash", "Space", "R", "U"])
    func keyWhileTheClickWaits(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Return")
        #expect(stage.press(key) == .consume)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click())
        #expect(stage.release(key) == .consume)
        stage.expectAtRest()
    }

    /// The keys of a fast typist overlap, so the next key often goes down before the one before comes up.
    @Test("The pointer goes on while Return is down, and Return clicks where the pointer is then",
          arguments: ["D", "Return"])
    func returnWhileThePointerMoves(firstUp: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.press("Return")
        #expect(stage.frame?.badge == "RELEASE TO ACT" && stage.pointer.heldButtons.isEmpty)
        stage.advance(by: .milliseconds(20))
        let place = DesktopPoint(x: 118, y: 100)
        #expect(stage.pointer.location == place)
        stage.release(firstUp)
        stage.advance(by: .milliseconds(20))
        stage.release(firstUp == "D" ? "Return" : "D")
        #expect(stage.pointer.primitives.suffix(2) == [.buttonDown(.primary), .buttonUp(.primary)])
        #expect(stage.pointer.pressPlaces == [place])
        stage.expectAtRest()
    }

    @Test("A movement key that is still held after the click of Return does not move the pointer in the next Free Mode")
    func movementKeyFromTheLastMode() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.tap("Return")
        let clicked = stage.pointer.events.count
        #expect(stage.pointer.primitives.suffix(2) == [.buttonDown(.primary), .buttonUp(.primary)])

        stage.openFreeMode()
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.events.count == clicked)
        stage.release("D")
        stage.press("D")
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.events.count > clicked)
    }

    @Test("Return does nothing while a scroll key or a button key is down", arguments: ["Slash", "R"])
    func returnWhileAnotherKeyIsDown(key: String) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press(key)
        let events = stage.pointer.events
        #expect(stage.press("Return") == .consume)
        #expect(stage.release("Return") == .consume)
        #expect(stage.pointer.events == events && stage.frame?.content == .freeMode)
    }

    @Test("If the mouse took the pointer to another display, Return clicks there")
    func returnOnAnotherDisplay() {
        let stage = RuntimeStage(displays: .twoDisplays), point = DesktopPoint(x: 1_500, y: 100)
        stage.openFreeMode()
        stage.pointer.location = point
        stage.tap("Return")
        #expect(stage.pointer.primitives == .click() && stage.pointer.pressPlaces == [point])
        stage.expectAtRest()
    }

    @Test("If macOS does not say where the pointer is, Return clicks nothing")
    func returnWithoutAPointer() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.location = nil
        stage.tap("Return")
        #expect(stage.pointer.requests.isEmpty)
        stage.expectAtRest()
    }

    @Test("If macOS refuses a click, Free Mode closes", arguments: ["Space", "Return"])
    func refusedClick(key: String) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.decide { $0.primitive.isPress ? .isRefused : .arrives }
        stage.tap(key)
        #expect(stage.pointer.events.isEmpty)
        #expect(stage.status == .ready)
        stage.expectAtRest()
    }

    @Test("If Return is the key of the primary button, it clicks and Free Mode stays open")
    func returnAsButtonKey() throws {
        let stage = RuntimeStage(try .testing(["freeMode.keys.leftButton": "Return"]))
        stage.openFreeMode()
        stage.press("Return")
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])
        stage.release("Return")
        #expect(stage.pointer.primitives == .click() && stage.frame?.content == .freeMode)
    }
}
