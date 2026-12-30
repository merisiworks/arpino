import Testing
@testable import ArpinoCore

/// A button key of Free Mode that stays down while the pointer moves. It drags what is under the pointer, like a button
/// of the mouse.
@Suite("Drags with a button key")
struct ButtonDragTests {
    // MARK: Moving an item

    @Test("The movement keys drag while a button key is down", arguments: ButtonKey.allCases)
    func drag(key: ButtonKey) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press(key.rawValue)
        stage.press("D")
        stage.advance(by: .milliseconds(20))
        stage.release("D")
        stage.release(key.rawValue)
        #expect(stage.pointer.primitives == [
            .buttonDown(key.button), .move(to: DesktopPoint(x: 106, y: 100)), .move(to: DesktopPoint(x: 112, y: 100)),
            .buttonUp(key.button),
        ])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("A movement key that is down before the button key drags, too")
    func movementKeyFirst() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        // The press comes in the middle of a step, and the next step counts from it.
        stage.advance(by: .milliseconds(15))
        stage.press("Space")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == [
            .move(to: DesktopPoint(x: 106, y: 100)), .buttonDown(.primary), .move(to: DesktopPoint(x: 112, y: 100)),
        ])
    }

    @Test("Free Mode goes on after a drag: move, scroll, click and drag again")
    func freeModeGoesOn() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.drag(with: "R", by: 1)
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.release("D")
        stage.tap("Slash", "Space")
        stage.drag(with: "E", by: 1)
        #expect(stage.pointer.primitives == [
            .buttonDown(.secondary), .move(to: DesktopPoint(x: 106, y: 100)), .buttonUp(.secondary),
            .move(to: DesktopPoint(x: 112, y: 100)),
            .lineScroll(PointerLineScrollDelta(horizontal: -3, vertical: 0)),
            .buttonDown(.primary), .buttonUp(.primary),
            .buttonDown(.middle), .move(to: DesktopPoint(x: 118, y: 100)), .buttonUp(.middle),
        ])
    }

    @Test("A slow drag adds up the parts of a point")
    func slowDrag() throws {
        let stage = RuntimeStage(try .testing(
            ["freeMode.speed": 25, "freeMode.easeInMilliseconds": 0]))
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        // A quarter of a point in each step. The pointer stands only on whole points.
        stage.advance(by: .milliseconds(80))
        #expect(stage.pointer.moves == [DesktopPoint(x: 101, y: 100), DesktopPoint(x: 102, y: 100)])
    }

    @Test("An item stops at the edge of the display and can come back")
    func edge() {
        let stage = RuntimeStage(.steady)
        stage.pointer.location = DesktopPoint(x: 10, y: 100)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("A")
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.moves == [DesktopPoint(x: 4, y: 100), DesktopPoint(x: 0, y: 100)])
        stage.release("A")
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 6, y: 100) && stage.pointer.heldButtons == [.primary])
    }

    /// The ways to send an item somewhere.
    enum Steering: CaseIterable {
        case movementKey, arrowKeys, arrowKeysDuringAStep, arrowKeysBeforeTheFrame, arrowKeysDuringAMovement
        case dragKey, dragKeyInTheGrid

        func pickUpAndMove(on stage: RuntimeStage) {
            switch self {
            case .dragKey: stage.openFreeMode()
            case .dragKeyInTheGrid:
                stage.openGrid()
                stage.tap("A", "Y")
            default:
                stage.openFreeMode()
                if self == .arrowKeysBeforeTheFrame { stage.holdFrames() }
                stage.press("Space")
            }
            switch self {
            case .movementKey: hold(for: 50, on: stage)
            case .arrowKeys: stage.tap("ArrowRight", "ArrowRight", "ArrowDown")
            case .arrowKeysDuringAStep:
                stage.pointer.once(.submitted, of: \.primitive.isMove) {
                    stage.typeMeanwhile("ArrowRight", "ArrowDown", "ArrowRight")
                }
                stage.tap("ArrowRight")
            case .arrowKeysBeforeTheFrame:
                stage.tap("ArrowRight", "ArrowDown", "ArrowRight")
                stage.showFrames()
            case .arrowKeysDuringAMovement:
                stage.pointer.once(.submitted, of: \.primitive.isMove) {
                    stage.typeMeanwhile("ArrowRight", "ArrowDown")
                }
                hold(for: 20, on: stage)
            case .dragKey, .dragKeyInTheGrid:
                stage.tap("U")
                stage.advance(by: .milliseconds(60))
                if self == .dragKeyInTheGrid { stage.tap("L", "J", "ArrowLeft", "M") }
                hold(for: 30, on: stage)
                stage.tap("ArrowDown", "ArrowDown")
            }
            stage.settle()
        }

        private func hold(for milliseconds: Int, on stage: RuntimeStage) {
            stage.press("D")
            stage.advance(by: .milliseconds(milliseconds))
            stage.release("D")
        }
    }

    /// For a knob or a 3D view, many apps take the pointer back after each move. They read only how far each one goes.
    @Test("An app that takes the pointer back after each move gets the whole way", arguments: Steering.allCases)
    func pointerIsTakenBack(steering: Steering) throws {
        let stage = RuntimeStage(.steady), knob = RuntimeStage(.steady)
        knob.pointer.isTakenBack = true
        for stage in [stage, knob] {
            steering.pickUpAndMove(on: stage)
            #expect(stage.pointer.heldButtons == [.primary])
        }
        let start = try #require(stage.pointer.pressPlaces.first ?? nil), end = try #require(stage.pointer.location)
        #expect(start != end && knob.pointer.location == start)
        let way = DesktopPoint(x: end.x - start.x, y: end.y - start.y)
        #expect(stage.pointer.dragDistance == way)
        #expect(knob.pointer.dragDistance == way)
    }

    // MARK: The overlay

    @Test("Keys that come before the overlay shows the button move the item after that")
    func keysBeforeTheFrame() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.holdFrames()
        stage.press("Space")
        stage.press("K")
        stage.press("D")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        stage.advance(by: .milliseconds(10))
        // K doubles the speed.
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .move(to: DesktopPoint(x: 112, y: 100))])
    }

    @Test("The item rests while the overlay is behind the keys")
    func lateFrameDuringTheDrag() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.holdFrames()
        stage.press("D")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.moves.isEmpty)
        stage.showFrames()
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100)])
    }

    @Test("The overlay says that a button is down and whether it drags")
    func words() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        #expect(stage.frame?.badge == "HOLDING")
        stage.press("D")
        #expect(stage.frame?.badge == "DRAGGING")
        stage.release("D")
        stage.release("Space")
        #expect(stage.frame?.badge == nil && stage.frame?.content == .freeMode)
    }

    @Test("The steps of a drag do not draw the overlay again", arguments: [DragKind.buttonKey, .toggleInFreeMode])
    func framesDuringTheDrag(kind: DragKind) {
        let stage = kind.begin()
        stage.press("D")
        let frames = stage.screen.frames.count, moves = stage.pointer.moves.count
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.moves.count == moves + 10 && stage.screen.frames.count == frames)
    }

    // MARK: Keys that come while a move is on its way

    /// What the person does while D moves the item, and where the item is 40 ms after that.
    enum NewerKey: CaseIterable {
        case oppositeDirection, slower, letGo

        var event: KeyEvent {
            switch self {
            case .oppositeDirection: .down("A")
            case .slower: .down("J")
            case .letGo: .up("D")
            }
        }
        /// From x = 106 on. A quarter of the speed makes 6 points in 40 ms.
        var x: Double { self == .slower ? 112 : 106 }
    }

    @Test("A move that is not posted yet gives way to a newer key", arguments: NewerKey.allCases)
    func newerKeyBeforeTheMove(key: NewerKey) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.pointer.once(.preparing) { #expect(stage.meanwhile(key.event) == .consume) }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100)])
        #expect(stage.pointer.heldButtons == [.primary])
        stage.advance(by: .milliseconds(40))
        #expect(stage.pointer.location == DesktopPoint(x: key.x, y: 100))
    }

    @Test("After the last check of a move, a newer key changes nothing", arguments: NewerKey.allCases)
    func newerKeyAfterTheCheck(key: NewerKey) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.pointer.once(.checked) { stage.meanwhile(key.event) }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100), DesktopPoint(x: 112, y: 100)])
        #expect(stage.pointer.heldButtons == [.primary])
    }

    @Test("If the button key comes up during a move, the button follows at once, even if the overlay is late")
    func releaseDuringAMove() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        stage.pointer.once(.posted) {
            stage.holdFrames()
            #expect(stage.meanwhile(.up("Space")) == .consume)
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives
            == [.buttonDown(.primary), .move(to: DesktopPoint(x: 106, y: 100)), .buttonUp(.primary)])
    }

    @Test("Of two opposite keys, the one that stays down moves the item")
    func oppositeKeys() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        stage.press("A")
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.moves.isEmpty)
        stage.release("D")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 94, y: 100)])
    }

    // MARK: Scroll keys

    @Test("While a button key holds an item, the scroll keys do nothing until they are pressed again")
    func scrollKeyDuringTheDrag() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        #expect(stage.press("Slash") == .consume)
        stage.press("D")
        stage.advance(by: .milliseconds(20))
        stage.release("D")
        stage.release("Space")
        stage.advance(by: .milliseconds(50))
        // Slash is still down.
        #expect(stage.pointer.primitives == [
            .buttonDown(.primary), .move(to: DesktopPoint(x: 106, y: 100)), .move(to: DesktopPoint(x: 112, y: 100)),
            .buttonUp(.primary),
        ])
        stage.release("Slash")
        stage.tap("Slash")
        #expect(stage.pointer.lineScrolls == [PointerLineScrollDelta(horizontal: -3, vertical: 0)])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("A scroll key that comes while a move is on its way does not stop the move")
    func scrollKeyDuringAMove() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        stage.pointer.once(.preparing) { #expect(stage.meanwhile(.down("Slash")) == .consume) }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .move(to: DesktopPoint(x: 106, y: 100))])
        #expect(stage.pointer.heldButtons == [.primary])
    }

    @Test("Two opposite scroll keys do nothing during a drag, even when only one is left", arguments: [true, false])
    func oppositeScrollKeys(releaseIsSeen: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Slash")
        stage.press("Period")
        stage.press("Space")
        let events = stage.pointer.events
        #expect(events.last?.primitive == .buttonDown(.primary))
        if releaseIsSeen {
            stage.release("Period")
        } else {
            // macOS hides the release, and a check of the held keys finds it.
            stage.heldKeys.update { _ = $0.remove("Period") }
        }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events == events && stage.frame?.content == .freeMode)
        stage.release("Space")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.primitives == events.map(\.primitive) + [.buttonUp(.primary)])
    }

    @Test("After a quick click, too, the scroll keys that were down do nothing until they are pressed again")
    func scrollKeysAfterAQuickClick() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Slash")
        stage.press("Period")
        // The button key is up again before macOS has confirmed that the button is down.
        stage.pointer.once(.posted, of: { $0.primitive.isPress }) { stage.meanwhile(.up("Space")) }
        stage.press("Space")
        #expect(stage.pointer.primitives.suffix(2) == .click())
        #expect(stage.pointer.lineScrolls.count == 2)
        stage.release("Period")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.pixelScrolls.isEmpty)
        stage.release("Slash")
        stage.press("Slash")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.lineScrolls.count == 3 && !stage.pointer.pixelScrolls.isEmpty)
    }

    @Test("A scroll key that goes down while the button goes up scrolls after that")
    func scrollKeyDuringTheRelease() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.posted, of: { $0.primitive.isRelease }) {
            #expect(stage.meanwhile(.down("Slash")) == .consume)
        }
        stage.release("Space")
        let line = PointerEffectPrimitive.lineScroll(PointerLineScrollDelta(horizontal: -3, vertical: 0))
        #expect(stage.pointer.primitives == .click() + [line])
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.pixelScrolls == [PointerPixelScrollDelta(horizontal: -6, vertical: 0)])
    }

    @Test("A scroll key that is tapped while the button goes up scrolls its lines after that")
    func shortScrollKeyDuringTheRelease() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.posted, of: { $0.primitive.isRelease }) {
            stage.meanwhile(.down("Slash"))
            stage.meanwhile(.up("Slash"))
        }
        stage.release("Space")
        stage.advance(by: .milliseconds(50))
        let line = PointerEffectPrimitive.lineScroll(PointerLineScrollDelta(horizontal: -3, vertical: 0))
        #expect(stage.pointer.primitives == .click() + [line] && stage.frame?.content == .freeMode)
    }

    // MARK: Back to the grid

    @Test("While a button key holds an item, G does nothing, and the drag goes on", arguments: [false, true])
    func gridKey(duringAStep: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        if duringAStep { stage.pointer.once(.posted) { stage.typeMeanwhile("G") } } else { stage.tap("G") }
        stage.advance(by: .milliseconds(10))
        #expect(stage.frame?.content == .freeMode && stage.pointer.heldButtons == [.primary])
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .move(to: DesktopPoint(x: 106, y: 100))])
        stage.release("Space")
        stage.tap("G")
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.pointer.heldButtons.isEmpty)
    }

    @Test("Keys right after a button key count one after the other, although its button is not up yet")
    func keysAfterTheButtonKey() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.posted, of: \.primitive.isRelease) { stage.typeMeanwhile("R", "G", "A") }
        stage.release("Space")
        #expect(stage.pointer.primitives == .click() + .click(.secondary) && stage.frame?.stage == .rowSelected)
    }

    // MARK: The person moves the mouse

    @Test("If the person moves the mouse while an item moves, Arpino lets go of it, closes the mode and says why",
          arguments: DragKind.allCases, [true, false])
    func mouseIsMoved(kind: DragKind, duringAStep: Bool) {
        let stage = kind.begin()
        if duringAStep {
            stage.pointer.once(.posted, of: \.primitive.isMove) { stage.kernel.mouseWasMoved() }
            // In the grid, these keys choose the destination.
            for key in stage.frame?.freeMode == nil ? ["A", "S", "D"] : ["ArrowRight"] { stage.tap(key) }
        } else {
            // The drag key has moved its item already.
            if kind == .buttonKey { stage.tap("ArrowRight") }
            stage.kernel.mouseWasMoved()
        }
        stage.settle()
        #expect(stage.pointer.primitives.last?.isRelease == true && stage.pointer.heldButtons.isEmpty)
        #expect(stage.status == .modeClosed(.dragEndedByMouse) && stage.frame == nil)
        #expect(stage.release(kind.key) == (kind.isHeld ? .consume : .passThrough))
        stage.expectAtRest()
    }

    /// The button keys work like the buttons of a mouse.
    @Test("While a trackball still rolls, a button key clicks and holds, and Free Mode stays open",
          arguments: ButtonKey.allCases, [20, 900])
    func trackballStillRolls(key: ButtonKey, milliseconds: Int) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        @Sendable func roll() {
            stage.pointer.location = DesktopPoint(x: stage.pointer.location!.x + 5, y: 100)
            stage.kernel.mouseWasMoved()
        }
        for clicks in 1...2 {
            stage.pointer.once(.submitted) { roll() }
            stage.press(key.rawValue)
            roll()
            stage.advance(by: .milliseconds(milliseconds))
            stage.pointer.once(.preparing) { roll() }
            stage.release(key.rawValue)
            roll()
            stage.settle()
            #expect(stage.pointer.primitives.count == 2 * clicks && stage.frame?.content == .freeMode)
        }
        #expect(stage.pointer.primitives == .click(key.button) + .click(key.button))
    }

    @Test("Late news about a drag that has ended leaves the next one alone", arguments: [true, false])
    func lateNews(freeModeWasClosed: Bool) throws {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        let first = try #require(stage.dragOwner)
        stage.release("Space")
        if freeModeWasClosed {
            stage.tap("Escape")
            stage.openFreeMode()
        }
        stage.press("Space")
        let frame = stage.frame
        stage.runtime.mouseTookOver(first)
        stage.settle()
        #expect(stage.frame == frame && stage.pointer.heldButtons == [.primary])
        stage.release("Space")
        #expect(stage.pointer.primitives == .click() + .click() && stage.frame?.content == .freeMode)
    }

    @Test("Late news about a drag that has ended does not stop a button that is just going down")
    func lateNewsDuringThePress() throws {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        let first = try #require(stage.dragOwner)
        stage.release("Space")
        // The kernel tells the runtime on a queue of its own, so its news can come at any moment.
        stage.pointer.once(.posted) { stage.runtime.mouseTookOver(first) }
        stage.press("Space")
        #expect(stage.pointer.heldButtons == [.primary] && stage.frame?.badge == "HOLDING")
    }

    @Test("Without a drag, the person can move the mouse while a mode is open", arguments: [SessionMode.grid, .free])
    func mouseIsMovedWithoutADrag(mode: SessionMode) {
        let stage = RuntimeStage(.steady)
        if mode == .free { stage.openFreeMode() } else { stage.openGrid() }
        let frame = stage.frame
        stage.kernel.mouseWasMoved()
        stage.settle()
        #expect(frame != nil && stage.frame == frame)
    }
}

private extension RuntimeStage {
    /// Presses a button key, moves the item to the right for some steps, and lets go.
    func drag(with key: String, by steps: Int) {
        press(key)
        press("D")
        advance(by: .milliseconds(10 * steps))
        release("D")
        release(key)
    }
}
