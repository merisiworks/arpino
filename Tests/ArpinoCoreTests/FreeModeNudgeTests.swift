import Testing
@testable import ArpinoCore

/// The arrow keys move the pointer in Free Mode by exact steps, and with it the item that a button key holds. The
/// pointer starts at (100, 100). `DragKeyMovementTests` has the steps of an item that the drag key holds.
@Suite("Exact steps in Free Mode")
struct FreeModeNudgeTests {
    // MARK: The pointer

    @Test("Each arrow key moves the pointer by one point its way, or by ten with Shift, and goes on while it is held",
          arguments: [("ArrowUp", 0, -1), ("ArrowDown", 0, 1), ("ArrowLeft", -1, 0), ("ArrowRight", 1, 0)], [1.0, 10])
    func arrows(arrow: (key: String, x: Double, y: Double), length: Double) {
        let stage = RuntimeStage(), modifiers: Set<KeyModifier> = length == 10 ? [.shift] : []
        stage.openFreeMode()
        for count in 1...3 {
            let event = count == 1 ? KeyEvent.down(arrow.key, modifiers) : .repeated(arrow.key, modifiers)
            #expect(stage.send(event) == .consume)
            let way = length * Double(count)
            #expect(stage.pointer.location == DesktopPoint(x: 100 + arrow.x * way, y: 100 + arrow.y * way))
        }
        #expect(stage.release(arrow.key) == .consume)
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.moves.count == 3 && stage.frame?.content == .freeMode)
    }

    @Test("The settings decide how far one step goes")
    func stepLength() throws {
        let stage = RuntimeStage(try .testing(["nudge.step": 4]))
        stage.openFreeMode()
        stage.tap("ArrowRight")
        stage.press("ArrowDown", [.shift])
        #expect(stage.pointer.location == DesktopPoint(x: 104, y: 140))
    }

    @Test("The pointer stays on the display, and one step back leads away from the edge")
    func edge() {
        let stage = RuntimeStage()
        stage.pointer.location = DesktopPoint(x: 1_435, y: 100)
        stage.openFreeMode()
        stage.press("ArrowRight", [.shift])
        stage.release("ArrowRight")
        #expect(stage.pointer.location == DesktopPoint(x: 1_439, y: 100))
        stage.tap("ArrowRight", "ArrowLeft")
        #expect(stage.pointer.location == DesktopPoint(x: 1_438, y: 100) && stage.pointer.moves.count == 2)
    }

    @Test("If the mouse took the pointer to another display, an arrow key closes Free Mode, as a movement key does")
    func otherDisplay() {
        let stage = RuntimeStage(displays: .twoDisplays)
        stage.openFreeMode()
        stage.pointer.location = DesktopPoint(x: 1_500, y: 100)
        #expect(stage.press("ArrowRight") == .consume)
        #expect(stage.pointer.events.isEmpty && stage.release("ArrowRight") == .consume)
        #expect(stage.status == .modeClosed(.pointerOnOtherDisplay))
        stage.expectAtRest()
    }

    @Test("While clicks are off, the arrow keys move nothing")
    func clicksOff() {
        let stage = RuntimeStage(clicksAreOn: false)
        stage.openFreeMode()
        #expect(stage.press("ArrowRight") == .consume && stage.release("ArrowRight") == .consume)
        #expect(stage.pointer.requests.isEmpty && stage.frame?.content == .freeMode)
    }

    @Test("Each step keeps Free Mode open for another ten seconds, also while the key is held")
    func timeLimit() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.advance(by: .seconds(9))
        stage.press("ArrowRight")
        stage.advance(by: .seconds(9))
        stage.send(.repeated("ArrowRight"))
        stage.advance(by: .milliseconds(9_999))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        stage.expectAtRest()
    }

    /// The status is where the pointer is not. It follows the pointer only with a new frame.
    @Test("After each step, the overlay is drawn again", arguments: [false, true])
    func overlay(withAnItem: Bool) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        if withAnItem { stage.press("Space") }
        let frames = stage.screen.frames.count
        stage.tap("ArrowRight", "ArrowDown")
        #expect(stage.screen.frames.count == frames + 2)
    }

    // MARK: Fast typing

    @Test("However fast the steps come, the pointer makes them all", arguments: FakePointer.Moment.allCases)
    func heldArrowKey(moment: FakePointer.Moment) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.once(moment) {
            for _ in 0..<20 { stage.meanwhile(.repeated("ArrowRight")) }
        }
        stage.press("ArrowRight")
        #expect(stage.pointer.moves == [DesktopPoint(x: 101, y: 100), DesktopPoint(x: 121, y: 100)])
    }

    /// The keys that act where the pointer is.
    enum NextKey: String, CaseIterable {
        case click = "Space", clickAndClose = "Return", pickUp = "U", grid = "G"
    }

    @Test("A key that comes right after an arrow key acts where the step ends",
          arguments: NextKey.allCases, FakePointer.Moment.allCases)
    func nextKey(key: NextKey, moment: FakePointer.Moment) {
        let stage = RuntimeStage(), end = DesktopPoint(x: 101, y: 100)
        stage.openFreeMode()
        stage.pointer.once(moment) {
            stage.meanwhile(.up("ArrowRight"))
            stage.typeMeanwhile(key.rawValue)
        }
        stage.press("ArrowRight")
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.location == end && stage.pointer.primitives.first == .move(to: end))
        switch key {
        case .click, .clickAndClose:
            #expect(stage.pointer.primitives == [.move(to: end)] + .click() && stage.pointer.pressPlaces == [end])
            #expect(stage.frame?.content == (key == .click ? .freeMode : nil))
        case .pickUp:
            #expect(stage.pointer.pressPlaces == [end] && stage.pointer.heldButtons == [.primary])
        case .grid:
            #expect(stage.pointer.primitives == [.move(to: end)] && stage.frame?.stage == .fullGrid)
        }
    }

    @Test("If the overlay is late, the steps and the click after them wait for it and keep their order")
    func lateOverlay() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.holdFrames()
        stage.press("K")
        stage.tap("ArrowRight", "ArrowRight", "ArrowDown", "Space", "ArrowRight")
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == [.move(to: DesktopPoint(x: 102, y: 101))] + .click()
            + [.move(to: DesktopPoint(x: 103, y: 101))])
    }

    @Test("Steps that come right after M begin at the chosen place")
    func afterTheChosenPlace() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.holdFrames()
        stage.tap("M", "ArrowRight", "ArrowRight", "Space")
        stage.showFrames()
        // First the middle of the cell, and then both steps at once.
        #expect(stage.pointer.primitives == [
            .move(to: DesktopPoint(x: 1_395, y: 28)), .move(to: DesktopPoint(x: 1_397, y: 28)),
        ] + .click())
    }

    @Test("While Return is down, a step still moves the pointer. Once Return is up, its click comes first")
    func besideReturn() {
        let stage = RuntimeStage(), end = DesktopPoint(x: 101, y: 100)
        stage.openFreeMode()
        stage.press("Return")
        stage.tap("ArrowRight")
        #expect(stage.pointer.primitives == [.move(to: end)])
        stage.pointer.once(.preparing) { #expect(stage.meanwhile(.down("ArrowRight")) == .consume) }
        stage.release("Return")
        #expect(stage.pointer.primitives == [.move(to: end)] + .click())
        #expect(stage.release("ArrowRight") == .consume)
        stage.expectAtRest()
    }

    @Test("If a step still waits for the overlay when Return comes up, the click goes where the step ends")
    func beforeReturn() {
        let stage = RuntimeStage(), end = DesktopPoint(x: 101, y: 100)
        stage.openFreeMode()
        stage.holdFrames()
        stage.press("Return")
        stage.tap("ArrowRight")
        stage.release("Return")
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == [.move(to: end)] + .click() && stage.pointer.pressPlaces == [end])
        stage.expectAtRest()
    }

    @Test("Once Return is up, a step moves nothing, also if the overlay is late with the click")
    func afterReturn() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Return", "ArrowRight")
        stage.showFrames()
        #expect(stage.pointer.primitives == .click())
        stage.expectAtRest()
    }

    // MARK: Beside a movement key

    @Test("A step that comes while the pointer moves begins where that move ends, and then the pointer goes on",
          arguments: FakePointer.Moment.allCases, [false, true])
    func duringAMove(moment: FakePointer.Moment, holdsAnItem: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        if holdsAnItem { stage.press("Space") }
        stage.press("D")
        stage.pointer.once(moment) { stage.typeMeanwhile("ArrowDown") }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100), DesktopPoint(x: 106, y: 101)])
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 112, y: 101))
    }

    @Test("A step that comes right before a move of the pointer goes first, and the move begins where it ends",
          arguments: [false, true])
    func beforeAMove(holdsAnItem: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        if holdsAnItem { stage.press("Space") }
        // The place that macOS names for the move is out of date after the step.
        stage.make(.move, at: .pointerRead) { stage.typeMeanwhile("ArrowDown") }
        #expect(stage.pointer.moves == [DesktopPoint(x: 100, y: 101)])
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 106, y: 101))
    }

    @Test("A movement or speed key that changes just before a step does not take the step back",
          arguments: [KeyEvent.up("D"), .up("K")])
    func otherKeyBeforeTheStep(key: KeyEvent) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.press("K")
        stage.pointer.once(.preparing) { stage.meanwhile(key) }
        stage.tap("ArrowDown")
        #expect(stage.pointer.location == DesktopPoint(x: 100, y: 101))
    }

    /// D comes up before the kernel has let its move go, so the pointer stays where it is.
    @Test("If the move before a step is not made, the step begins where the pointer is", arguments: [false, true])
    func afterAMoveThatIsNotMade(holdsAnItem: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        if holdsAnItem { stage.press("Space") }
        stage.press("D")
        stage.pointer.once(.preparing) {
            stage.meanwhile(.up("D"))
            stage.typeMeanwhile("ArrowRight", "ArrowRight", "ArrowDown")
            if holdsAnItem { stage.meanwhile(.up("Space")) } else { stage.typeMeanwhile("Return") }
        }
        stage.advance(by: .milliseconds(10))
        let place = DesktopPoint(x: 102, y: 101)
        #expect(stage.pointer.primitives == (holdsAnItem
            ? [.buttonDown(.primary), .move(to: place), .buttonUp(.primary)]
            : [.move(to: place)] + .click()))
    }

    // MARK: An item

    @Test("While a button key holds an item, the arrow keys move the item", arguments: ButtonKey.allCases)
    func item(key: ButtonKey) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press(key.rawValue)
        stage.tap("ArrowRight", "ArrowRight")
        stage.press("ArrowDown", [.shift])
        stage.release("ArrowDown")
        stage.release(key.rawValue)
        #expect(stage.pointer.primitives == [
            .buttonDown(key.button), .move(to: DesktopPoint(x: 101, y: 100)), .move(to: DesktopPoint(x: 102, y: 100)),
            .move(to: DesktopPoint(x: 102, y: 110)), .buttonUp(key.button),
        ])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("However fast the keys come, the item goes to its last step before it drops",
          arguments: FakePointer.Moment.allCases)
    func fastDrag(moment: FakePointer.Moment) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.once(moment) {
            stage.typeMeanwhile("ArrowRight", "ArrowRight")
            stage.meanwhile(.up("Space"))
        }
        stage.press("Space")
        #expect(stage.pointer.primitives == [
            .buttonDown(.primary), .move(to: DesktopPoint(x: 102, y: 100)), .buttonUp(.primary),
        ])
    }

    @Test("If the overlay is late, the button still goes down before the first step")
    func lateOverlayWithAnItem() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.holdFrames()
        stage.press("Space")
        stage.tap("ArrowRight")
        stage.release("Space")
        #expect(stage.pointer.primitives.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == [
            .buttonDown(.primary), .move(to: DesktopPoint(x: 101, y: 100)), .buttonUp(.primary),
        ])
    }

    @Test("A step that comes after the release of the button key waits for the drop and moves only the pointer",
          arguments: FakePointer.Moment.allCases)
    func stepAfterTheRelease(moment: FakePointer.Moment) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(moment, of: \.primitive.isRelease) { stage.typeMeanwhile("ArrowRight") }
        stage.release("Space")
        #expect(stage.pointer.primitives == .click() + [.move(to: DesktopPoint(x: 101, y: 100))])
    }

    @Test("If the button key reads as up, the item makes its step only if the release still comes",
          arguments: [true, false])
    func hiddenRelease(releaseCame: Bool) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("Space")
        stage.hideRelease(of: "Space")
        stage.tap("ArrowRight")
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])
        if releaseCame {
            stage.advance(by: .milliseconds(20))
            stage.release("Space")
            #expect(stage.pointer.primitives == [
                .buttonDown(.primary), .move(to: DesktopPoint(x: 101, y: 100)), .buttonUp(.primary),
            ])
        } else {
            stage.advance(by: .milliseconds(30))
            #expect(stage.pointer.events.count == 2 && stage.pointer.events.last == .lastResort)
            stage.expectAtRest()
        }
    }
}
