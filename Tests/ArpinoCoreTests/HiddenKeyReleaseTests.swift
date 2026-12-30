import Testing
@testable import ArpinoCore

/// macOS does not tell Arpino about every key that goes up, for example while a password field has the keyboard. So the
/// kernel also reads the held keys itself: before each step, and every 50 milliseconds.
@Suite("A key whose release macOS hides")
struct HiddenKeyReleaseTests {
    // MARK: Keys that move, scroll or change the speed

    @Test("A movement or scroll key counts as up from the next step on, and Free Mode stays open", arguments: [
        "D", "Comma",
    ])
    func nextStep(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press(key)
        stage.advance(by: .milliseconds(20))
        stage.hideRelease(of: key)
        let events = stage.pointer.events
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events == events)
        #expect(stage.frame?.freeMode?.keys == FreeModeHeldKeys())
        #expect(stage.timers.pending == "limits 1", "only the time limit still runs")
    }

    @Test("If nothing moves, a timer finds the hidden release after 50 milliseconds at the latest",
          arguments: [["K"], ["K", "A", "D"]])
    func noStep(keys: [String]) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in keys { stage.press(key) }
        for key in keys { stage.hideRelease(of: key) }
        stage.advance(by: .milliseconds(50))
        #expect(stage.frame?.freeMode?.keys == FreeModeHeldKeys())
        #expect(stage.pointer.requests.isEmpty && stage.timers.pending == "limits 1")
    }

    @Test("However late the next read or the release comes, a movement key that was found up closes nothing",
          arguments: [false, true])
    func lateRead(releaseComes: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.pointer.once(.preparing) {
            // The last check of the first step finds D up. With A down as well, no other step follows.
            stage.hideRelease(of: "D")
            stage.meanwhile(.down("A"))
        }
        // The step was after 10 milliseconds, and the timer comes after 50. A button key would have only 30.
        stage.advance(by: .milliseconds(45))
        if releaseComes { #expect(stage.release("D") == .consume) }
        stage.advance(by: .milliseconds(15))
        #expect(stage.frame?.freeMode?.keys.heldDirections == [.left])
        #expect(stage.pointer.moves == [DesktopPoint(x: 94, y: 100)])
    }

    @Test("A speed key counts as up from the next step on, and the pointer goes on at its normal speed")
    func speedKey() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("D")
        stage.press("K")
        // The slow start is over after this time, and it does not begin again.
        stage.advance(by: .milliseconds(250))
        #expect(stage.pointer.location?.x == 250)
        stage.hideRelease(of: "K")
        // The step after 10 milliseconds finds the key up. The time of the normal speed begins there.
        stage.advance(by: .milliseconds(30))
        #expect(stage.pointer.location?.x == 262)
    }

    @Test("A key that is really held moves on and on")
    func reallyHeld() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("J")
        stage.press("D")
        stage.advance(by: .seconds(4))
        #expect(stage.pointer.location == DesktopPoint(x: 700, y: 100))
    }

    @Test("After a hidden release, the next press works, whether the late release comes or not",
          arguments: [false, true])
    func nextPress(lateRelease: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.hideRelease(of: "D")
        stage.advance(by: .milliseconds(100))
        #expect(stage.send(.repeated("D")) == .consume)
        if lateRelease { #expect(stage.send(.up("D")) == .consume) }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.requests.isEmpty)

        #expect(stage.press("D") == .consume)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.count == 1)
    }

    @Test("Once a read has found a movement key up, a later read does not bring its press back")
    func movementKeyReadsAsDownAgain() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        // The last check of the first step finds the key up.
        stage.pointer.once(.preparing) { stage.hideRelease(of: "D") }
        stage.advance(by: .milliseconds(10))
        stage.hidePress(of: "D")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events.isEmpty && stage.frame?.freeMode?.keys == FreeModeHeldKeys())
    }

    // MARK: A second press without a release between

    @Test("A second press of a scroll key scrolls its lines too, and the page goes on at the same speed")
    func secondPress() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        #expect(stage.send(.down("Comma")) == .consume)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == [.lineScroll(.down), .lineScroll(.down), .scroll(.down(6))])
        stage.release("Comma")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events.count == 3)
    }

    @Test("A new press counts, although a read from the moment before says that the key is up", arguments: [
        ["J", "D"], ["A", "D"], ["Comma", "M"],
    ])
    func newPressDuringRead(keys: [String]) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in keys { stage.press(key) }
        let held = stage.frame?.freeMode?.keys
        stage.hideRelease(of: keys[0])
        stage.duringRead(of: keys[0]).once { stage.meanwhile(.down(keys[0])) }
        stage.advance(by: .milliseconds(50))
        #expect(stage.frame?.freeMode?.keys == held)
    }

    @Test("New presses count, although the runtime still follows the hidden releases before them", arguments: [
        ["D", "W"], ["Comma", "Slash"], ["J", "K"],
    ], [false, true])
    func newPressDuringRelease(keys: [String], lateReleases: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in keys { stage.press(key) }
        let held = stage.frame?.freeMode?.keys
        for key in keys { stage.hideRelease(of: key) }
        // The next check finds both keys up, and the runtime releases one after the other. While the overlay gets the
        // first release, both keys go down again.
        stage.screen.beforePresent.once {
            for key in keys {
                if lateReleases { stage.meanwhile(.up(key)) }
                stage.meanwhile(.down(key))
            }
        }
        stage.advance(by: .milliseconds(50))
        #expect(stage.frame?.freeMode?.keys == held)
    }

    // MARK: Keys that hold a button

    @Test("The release of a button key counts for 30 milliseconds after the first read as up, even if a timer is late",
          arguments: FirstRead.allCases, [(29_999_999, true), (30_000_000, false)] as [(UInt64, Bool)])
    func lateButtonRelease(firstRead: FirstRead, time: (nanoseconds: UInt64, isEnough: Bool)) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.findSpaceUp(by: firstRead) {
            stage.clock.update { $0 += time.nanoseconds }
            #expect(stage.meanwhile(.up("Space")) == .consume)
        }
        stage.settle()
        var events = [FakePointer.Event(primitive: .buttonDown(.primary))]
        events.append(.init(primitive: .buttonUp(.primary), isCleanup: !time.isEnough))
        if firstRead == .timerBeforeButton, !time.isEnough { events = [] }
        #expect(stage.pointer.events == events)
        #expect(stage.frame?.content == (time.isEnough ? .freeMode : nil))
    }

    @Test("If a key event comes during the read that finds a button key up, the press of that key is still over",
          arguments: ["Space", "U"], [false, true])
    func keyEventDuringRead(key: String, duringMove: Bool) throws {
        let settings = try RuntimeSettings.testing(["freeMode.easeInMilliseconds": 0, "drag.gesture": "hold"])
        for event in [KeyEvent.down("Z"), .repeated(key), .down(key)] {
            let stage = RuntimeStage(settings)
            stage.openFreeMode()
            stage.press(key)
            // The keys are read in the order of their names, so W comes last.
            if duringMove { stage.press("W") }
            let events = stage.pointer.events
            stage.hideRelease(of: key)
            stage.duringRead(of: duringMove ? "W" : key).once {
                // Because of the event, the kernel reads again. Now the key is down.
                stage.hidePress(of: key)
                stage.meanwhile(event)
            }
            stage.advance(by: .milliseconds(80))
            #expect(stage.pointer.events == events + [.lastResort])
            stage.expectAtRest()
        }
    }

    @Test("If the release of a button key comes during the read, it clicks, and the next press of the key counts")
    func releaseDuringRead() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.hideRelease(of: "Space")
        stage.duringRead(of: "Space").once {
            stage.release("Space")
            stage.press("Space")
        }
        stage.advance(by: .milliseconds(200))
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary), .buttonDown(.primary)])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("A drag key that only needs a tap holds nothing, so its hidden release closes nothing")
    func tappedDragKey() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("U")
        stage.hideRelease(of: "U")
        stage.advance(by: .milliseconds(200))
        #expect(stage.frame?.content == .freeMode)
        #expect(stage.send(.up("U")) == .consume)
        #expect(stage.pointer.heldButtons == [.primary], "the late release still picks up the item")
    }

    // MARK: Keys whose release clicks

    /// A click that waits for the release of its key.
    enum LostClick: CaseIterable {
        case lastLetter, clickKey, suggestion, label, checkbox, continuousGrid, lastLetterInContinuousGrid, repeatKey

        /// Everything until that key is down.
        func begin() throws -> (stage: RuntimeStage, key: String, place: DesktopPoint) {
            let stage = RuntimeStage(isGuided: self == .suggestion)
            switch self {
            case .label, .checkbox:
                try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .checkBox]))
                if self == .checkbox { stage.tap("B") }
                stage.tap("A")
            case .continuousGrid, .repeatKey:
                stage.openGrid()
                stage.tap("B", "A")
                if self == .repeatKey { stage.tap("Space") }
            case .lastLetter, .clickKey, .suggestion, .lastLetterInContinuousGrid:
                stage.openGrid()
                if self == .lastLetterInContinuousGrid { stage.tap("B") }
                stage.tap("A")
                if self != .clickKey { stage.tap("Y") }
                if self == .suggestion {
                    stage.tap("H")
                    try stage.findButton()
                }
            }
            let key = switch self {
            case .lastLetter, .lastLetterInContinuousGrid: "H"
            case .repeatKey: "Tab"
            case .clickKey, .suggestion, .label, .checkbox, .continuousGrid: "Space"
            }
            stage.press(key)
            let place = switch self {
            case .lastLetter, .lastLetterInContinuousGrid: DesktopPoint(x: 1384, y: 21)
            case .clickKey, .continuousGrid, .repeatKey: DesktopPoint(x: 720, y: 28)
            case .suggestion: ManualGuidedSearches.button.point
            case .label, .checkbox: DesktopPoint(x: 185, y: 198)
            }
            return (stage, key, place)
        }

        var staysOpen: Bool { [.checkbox, .continuousGrid, .lastLetterInContinuousGrid, .repeatKey].contains(self) }
    }

    @Test("If its key goes down again, only the new press clicks, and the mode goes on as after any other click",
          arguments: LostClick.allCases)
    func lostClick(click: LostClick) throws {
        let (stage, key, place) = try click.begin(), events = stage.pointer.primitives
        stage.hideRelease(of: key)
        stage.press(key)
        #expect(stage.pointer.primitives == events && stage.controls.checks.isEmpty && stage.guided.checks.isEmpty)
        stage.release(key)
        if click == .suggestion { try stage.confirmSuggestion() }
        if click == .label || click == .checkbox { try stage.confirmControl() }
        #expect(stage.pointer.primitives == events + .click(at: place))
        guard click.staysOpen else { return stage.expectAtRest() }
        // Nothing waits any more.
        stage.tap("S")
        #expect(click == .checkbox ? stage.chosenLabel == "S" : stage.frame?.stage == .rowSelected)
    }

    @Test("The new press clicks where the arrow keys have moved the spot", arguments: [
        (["A"], "Space", DesktopPoint(x: 721, y: 28)), (["A", "Y"], "H", DesktopPoint(x: 1385, y: 21)),
    ])
    func nudgedSpot(keys: [String], key: String, place: DesktopPoint) {
        let stage = RuntimeStage()
        stage.openGrid()
        for key in keys { stage.tap(key) }
        stage.press(key)
        stage.tap("ArrowRight")
        stage.hideRelease(of: key)
        stage.tap(key)
        #expect(stage.pointer.primitives == .click(at: place))
        stage.expectAtRest()
    }

    @Test("What was typed behind such a click is forgotten with it. The overlay shows what was chosen before its key",
          arguments: [(["A"], "Space"), (["A", "Y"], "Space"), (["A", "Y"], "H")])
    func keysBehindALostClick(keys: [String], key: String) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B")
        for key in keys { stage.tap(key) }
        let before = stage.frame
        stage.press(key)
        #expect(stage.frame?.releaseActs == true)
        // These are meant for the next grid.
        stage.tap("S", "D", "F")
        stage.hideRelease(of: key)
        stage.tap(key)
        #expect(stage.pointer.requests.isEmpty && stage.frame?.releaseActs == false)
        #expect(stage.frame?.layout == before?.layout && stage.frame?.markedPoint == before?.markedPoint)
        stage.advance(by: .milliseconds(400))
        stage.tap(key)
        #expect(stage.pointer.primitives.count == 3 && stage.frame?.stage == .fullGrid)
    }

    @Test("A shortcut with the same key does not click either, and it opens its mode")
    func shortcutWithTheSameKey() throws {
        let stage = RuntimeStage(try .testing(["shortcuts.quickMode": "control+option+H"]))
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.hideRelease(of: "H")
        try stage.openQuickMode(.named)
        #expect(stage.pointer.requests.isEmpty && stage.labels == ["A", "S", "D"])
    }

    @Test("A key that waits for a mode and whose release is lost does not keep a shortcut from the app in front")
    func shortcutWithAWaitingKey() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        #expect(stage.press("P") == .consume)
        stage.hideRelease(of: "P")
        #expect(stage.press("P", [.control, .option, .command]) == .passThrough && stage.release("P") == .passThrough)
        // Nobody knows what the first press was for.
        try stage.windows.latest().find()
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    // MARK: After Free Mode

    @Test("The next press of a key that was held at the end goes to the front app", arguments: [false, true])
    func afterFreeMode(releaseIsHidden: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("M")
        stage.tap("Escape")
        if releaseIsHidden {
            stage.hideRelease(of: "M")
        } else {
            #expect(stage.send(.repeated("M")) == .consume && stage.release("M") == .consume)
        }
        #expect(stage.press("M") == .passThrough && stage.release("M") == .passThrough)
        stage.openGrid()
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    @Test("If the stream of key events breaks after a hidden release, the late release goes to the front app")
    func brokenStream() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.hideRelease(of: "D")
        stage.advance(by: .milliseconds(10))
        stage.runtime.inputStreamDisconnected()
        #expect(stage.send(.up("D")) == .passThrough)
    }

    @Test("A password field that hides the release of the Space bar does not keep the grid from opening")
    func shortcutAfterPassword() {
        let stage = RuntimeStage()
        #expect(stage.press("Space") == .passThrough, "typed in the front app")
        stage.hideRelease(of: "Space")
        stage.runtime.protectedInputDidBegin()
        stage.openGrid()
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    @Test("While nothing is open, a password field changes nothing")
    func passwordField() {
        let stage = RuntimeStage()
        let statuses = stage.statuses
        stage.runtime.protectedInputDidBegin()
        #expect(stage.statuses == statuses)
        stage.expectAtRest()
    }

    @Test("While nothing is open, the front app gets every key, even if macOS has hidden its press")
    func typing() {
        let stage = RuntimeStage()
        let events: [KeyEvent] = [
            .repeated("K"), .up("K"),
            .down("A"), .repeated("A"), .down("S"), .up("A"), .down("A"), .up("S"), .up("A"),
        ]
        #expect(events.map { stage.send($0) } == events.map { _ in .passThrough })
        stage.expectAtRest()
    }
}

extension HiddenKeyReleaseTests {
    /// Who finds out first that a button key is up.
    enum FirstRead: CaseIterable {
        /// Nothing moves, so it is the timer.
        case timer
        /// The timer too, but the button itself is not down yet.
        case timerBeforeButton
        /// A step of the pointer waits for its last check, and that check finds out.
        case lastCheckOfStep
    }
}

private extension RuntimeStage {
    /// Presses Space and hides its release. The action runs as soon as this read has found the key up.
    func findSpaceUp(by read: HiddenKeyReleaseTests.FirstRead, _ action: () -> Void) {
        switch read {
        case .timer:
            press("Space")
            hideRelease(of: "Space")
            advance(by: .milliseconds(50))
            action()
        case .timerBeforeButton:
            let press = PausePoint()
            pointer.once(.preparing) { press.stop() }
            meanwhile(.down("Space"))
            #expect(press.waitUntilReached())
            hideRelease(of: "Space")
            timers.heldKeys.fireNext()
            action()
            press.resume()
        case .lastCheckOfStep:
            press("Space")
            press("D")
            pointer.once(.preparing) { [self] in hideRelease(of: "Space") }
            advance(by: .milliseconds(10))
            action()
        }
    }
}
