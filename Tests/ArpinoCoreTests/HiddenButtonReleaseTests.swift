import Testing
@testable import ArpinoCore

/// macOS can hide that a key came up, for example while a password field has the keyboard. If that key holds a mouse
/// button, the button must not stay down. But nobody saw the release, so it clicks nothing and drops nothing either.
///
/// So Arpino reads the key itself, before each step and at least every 50 ms. If a read finds it up, its release has 30
/// ms more to come.
@Suite("Hidden releases of keys that hold a button")
struct HiddenButtonReleaseTests {
    // MARK: The item rests

    @Test("An item is let go where it is when its key is up", arguments: DragKind.withHeldKey)
    func restingItem(kind: DragKind) {
        let stage = kind.begin()
        stage.advance(by: .milliseconds(500))
        let events = stage.pointer.events
        #expect(stage.pointer.heldButtons == [.primary])

        stage.hideRelease(of: kind.key)
        stage.advance(by: .milliseconds(80))
        #expect(stage.pointer.events == events + [.lastResort])
        stage.expectAtRest()
        #expect(stage.release(kind.key) == .consume)
    }

    @Test("A release that comes less than 30 ms after its key was read as up counts as always",
          arguments: DragKind.withHeldKey)
    func releaseInTime(kind: DragKind) {
        let stage = kind.begin()
        stage.hideRelease(of: kind.key)
        stage.advance(by: .milliseconds(79))
        #expect(stage.release(kind.key) == .consume)
        #expect(stage.pointer.events.last == .init(primitive: .buttonUp(.primary)))
        // The drag key closes everything when it drops the item.
        #expect(stage.frame?.content == (kind == .buttonKey ? .freeMode : nil))
    }

    @Test("A release 30 ms after its key was read as up comes too late, even if no timer has noticed that",
          arguments: DragKind.withHeldKey)
    func releaseTooLate(kind: DragKind) {
        let stage = kind.begin()
        stage.hideRelease(of: kind.key)
        stage.advance(by: .milliseconds(50))
        stage.clock.update { $0 += Duration.milliseconds(30).nanoseconds }
        #expect(stage.release(kind.key) == .consume)
        #expect(stage.pointer.events.last == .lastResort)
        stage.expectAtRest()
    }

    @Test("Once a key was read as up, it no longer holds the item, even if it is read as down again",
          arguments: DragKind.withHeldKey)
    func readAsDownAgain(kind: DragKind) {
        let stage = kind.begin()
        stage.hideRelease(of: kind.key)
        stage.advance(by: .milliseconds(50))
        // The person has pressed it again, and macOS has hidden that as well.
        stage.hidePress(of: kind.key)
        stage.advance(by: .milliseconds(30))
        #expect(stage.pointer.events.last == .lastResort)
        stage.expectAtRest()
    }

    @Test("If the key is up when the person chooses a destination, the item goes there only if the release still comes",
          arguments: [true, false])
    func destination(releaseCame: Bool) {
        let stage = DragKind.hold.begin()
        let events = stage.pointer.events
        stage.hideRelease(of: "U")
        stage.tap("A", "S", "D")
        #expect(stage.pointer.events == events)
        if releaseCame {
            stage.advance(by: .milliseconds(20))
            #expect(stage.release("U") == .consume)
            #expect(stage.pointer.location == DesktopPoint(x: 146, y: 7))
            #expect(stage.pointer.events.last == .init(primitive: .buttonUp(.primary)))
        } else {
            stage.advance(by: .milliseconds(80))
            #expect(stage.pointer.events == events + [.lastResort])
        }
        stage.expectAtRest()
    }

    @Test("With Hold, nothing is pressed if the drag key is up before the overlay shows the pickup")
    func beforeThePickup() {
        let stage = RuntimeStage(.steadyHold)
        stage.openFreeMode()
        stage.holdFrames()
        stage.press("U")
        stage.hideRelease(of: "U")
        stage.advance(by: .milliseconds(80))
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    // MARK: The item moves

    @Test("The first step that finds the key up does not move the item", arguments: [
        DragKind.buttonKey, .holdInFreeMode,
    ])
    func movingItem(kind: DragKind) {
        let stage = kind.begin()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        let events = stage.pointer.events
        stage.hideRelease(of: kind.key)
        // That step comes 10 ms later, and then the 30 ms begin.
        stage.advance(by: .milliseconds(39))
        #expect(stage.pointer.events == events)
        stage.advance(by: .milliseconds(1))
        #expect(stage.pointer.events == events + [.lastResort])
        stage.expectAtRest()
    }

    @Test("The 30 ms for a late release do not begin again with the next read")
    func firstReadCounts() {
        let stage = DragKind.buttonKey.begin()
        stage.advance(by: .milliseconds(5))
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.hideRelease(of: "Space")
        // The next step finds Space up, 25 ms after its press. Nothing moves any more, and the next read is at 50 ms.
        stage.advance(by: .milliseconds(10))
        stage.release("D")
        stage.advance(by: .milliseconds(29))
        #expect(stage.pointer.heldButtons == [.primary])
        stage.advance(by: .milliseconds(1))
        #expect(stage.pointer.heldButtons.isEmpty)
        stage.expectAtRest()
    }

    @Test("The 30 ms for a late release also begin if the last check of a move finds the key up", arguments: [
        DragKind.buttonKey, .holdInFreeMode,
    ])
    func lastCheckOfAMove(kind: DragKind) {
        let stage = kind.begin()
        // Now the next read without a move is 50 ms away.
        stage.advance(by: .milliseconds(50))
        stage.press("D")
        stage.pointer.once(.preparing) { stage.hideRelease(of: kind.key) }
        stage.advance(by: .milliseconds(10))
        stage.release("D")
        let events = stage.pointer.events
        stage.advance(by: .milliseconds(29))
        #expect(stage.pointer.events == events && stage.pointer.heldButtons == [.primary])
        stage.advance(by: .milliseconds(1))
        #expect(stage.pointer.events == events + [.lastResort])
        stage.expectAtRest()
    }

    @Test("If a movement key is up, only the move that waits is left out")
    func movementKey() {
        let stage = DragKind.buttonKey.begin()
        stage.press("D")
        stage.pointer.once(.preparing) { stage.hideRelease(of: "D") }
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])
        #expect(stage.release("D") == .consume)
        // The drag goes on.
        stage.press("A")
        stage.advance(by: .milliseconds(10))
        stage.release("A")
        stage.release("Space")
        #expect(stage.pointer.primitives
            == [.buttonDown(.primary), .move(to: DesktopPoint(x: 94, y: 100)), .buttonUp(.primary)])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("A check that finds the key up also stops a move that waits")
    func checkDuringAMove() {
        let stage = DragKind.buttonKey.begin()
        stage.press("D")
        stage.pointer.once(.preparing) {
            stage.hideRelease(of: "Space")
            stage.timers.heldKeys.fireNext()
            stage.hidePress(of: "Space")
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])
        stage.advance(by: .milliseconds(30))
        #expect(stage.pointer.primitives == .click())
        stage.expectAtRest()
    }

    // MARK: The button is not down yet

    @Test("If the key is up again before its button goes down, only a release that came makes a click",
          arguments: [true, false])
    func keyIsUpBeforeThePress(releaseCame: Bool) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.once(.preparing) {
            if releaseCame { stage.meanwhile(.up("Space")) } else { stage.hideRelease(of: "Space") }
        }
        stage.press("Space")
        stage.advance(by: .milliseconds(30))
        #expect(stage.pointer.primitives == (releaseCame ? .click() : []))
        #expect(stage.frame?.content == (releaseCame ? .freeMode : nil))
    }

    /// A very short tap: the last check of the press reads the key, and the event of its release comes a moment later.
    @Test("The release can also come up to 30 ms after the last check, and the click follows then",
          arguments: [0, 29, 30])
    func releaseAfterTheLastCheck(milliseconds: Int) {
        let stage = RuntimeStage(), isInTime = milliseconds < 30
        stage.openFreeMode()
        stage.pointer.once(.preparing) { stage.hideRelease(of: "Space") }
        stage.press("Space")
        #expect(stage.pointer.events.isEmpty && stage.frame?.content == .freeMode)
        // No timer has noticed yet that the time is over.
        stage.clock.update { $0 += Duration.milliseconds(milliseconds).nanoseconds }
        #expect(stage.release("Space") == .consume)
        #expect(stage.pointer.primitives == (isInTime ? .click() : []))
        #expect(stage.frame?.content == (isInTime ? .freeMode : nil))
        // Nothing of it is left. The next tap clicks as always.
        if !isInTime { stage.openFreeMode() }
        stage.tap("R")
        #expect(stage.pointer.primitives.suffix(2) == .click(.secondary))
    }

    @Test("A shortcut that comes before the late release still takes the click back")
    func shortcutBeforeTheLateRelease() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.once(.preparing) { stage.hideRelease(of: "Space") }
        stage.press("Space")
        #expect(stage.press("1", [.command]) == .passThrough)
        stage.release("Space")
        #expect(stage.pointer.events.isEmpty && stage.frame == nil)
        #expect(stage.status == .modeClosed(.clickCancelledByKey))
    }

    @Test("If the drag key is up during the pickup, the item goes to a chosen spot only if the release comes",
          arguments: 0..<5, [true, false])
    func destinationDuringThePickup(step: Int, releaseCame: Bool) {
        let stage = RuntimeStage(.steadyHold)
        stage.openGrid()
        stage.tap("U", "A", "Y", "H")
        stage.pointer.once(.preparing, ofEvent: step) {
            stage.runtime.tap("A", "S", "D")
            stage.hideRelease(of: "U")
        }
        stage.press("U")
        #expect(stage.pointer.events.count == step)
        if releaseCame {
            stage.advance(by: .milliseconds(20))
            #expect(stage.release("U") == .consume)
            #expect(stage.pointer.location == DesktopPoint(x: 146, y: 7))
            #expect(stage.pointer.events.last == .init(primitive: .buttonUp(.primary)))
        } else {
            stage.advance(by: .milliseconds(30))
            // The button is down from the third step on.
            #expect(stage.pointer.events.count == (step < 2 ? step : step + 1))
            #expect(stage.pointer.events.contains(where: \.isCleanup) == (step >= 2))
        }
        stage.expectAtRest()
    }

    @Test("If the drag key is up during a pickup, the pickup goes no further", arguments: 0..<5)
    func pickup(step: Int) {
        let stage = RuntimeStage(.steadyHold)
        stage.openGrid()
        stage.tap("U", "A", "Y", "H")
        // A pickup has five steps: the move to the item, the press and three small moves.
        stage.pointer.once(.preparing, ofEvent: step) { stage.hideRelease(of: "U") }
        stage.press("U")
        // Once the button is down, the key's release may still come for 30 ms.
        stage.advance(by: .milliseconds(30))
        let buttonIsDown = step > 1
        #expect(stage.pointer.events.count == step + (buttonIsDown ? 1 : 0))
        #expect(stage.pointer.events.last?.isCleanup == (step == 0 ? nil : buttonIsDown))
        stage.expectAtRest()
    }

    // MARK: A second press

    @Test("A second press shows that the release was hidden, so the item is let go", arguments: DragKind.withHeldKey)
    func secondPress(kind: DragKind) {
        let stage = kind.begin()
        let events = stage.pointer.events
        #expect(stage.press(kind.key) == .consume)
        #expect(stage.pointer.events == events + [.lastResort])
        #expect(stage.release(kind.key) == .consume)
        stage.expectAtRest()
    }

    /// While macOS still has a step, every key waits for its turn. But this press may not wait, and nobody may forget
    /// that its key holds the button.
    @Test("The same is true while a step moves the item, however many releases were hidden", arguments: 1...3)
    func secondPressDuringAStep(hiddenReleases: Int) {
        let stage = RuntimeStage(.steady.with(\.freeMode.autoOffSeconds, nil))
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.submitted, of: \.primitive.isMove) {
            for _ in 0..<hiddenReleases {
                stage.hideRelease(of: "Space")
                stage.meanwhile(.down("Space"))
            }
        }
        stage.press("ArrowRight")
        #expect(stage.pointer.events == [
            .init(primitive: .buttonDown(.primary)), .init(primitive: .move(to: DesktopPoint(x: 101, y: 100))),
            .lastResort,
        ])
        stage.release("Space")
        stage.release("ArrowRight")
        stage.expectAtRest()
    }

    /// The taps of the drag key, if it need not stay down.
    enum DragKeyTap: CaseIterable {
        case beforeChoosing, toPickUp, toPickUpInFreeMode, toDrop
    }

    @Test("With Toggle, a second press of the drag key before its release closes the mode",
          arguments: DragKeyTap.allCases)
    func secondPressOfATap(tap: DragKeyTap) {
        let stage = tap == .toDrop ? DragKind.toggle.begin() : RuntimeStage()
        switch tap {
        case .beforeChoosing: stage.openGrid()
        case .toPickUp:
            stage.openGrid()
            stage.tap("U", "A", "Y", "H")
        case .toPickUpInFreeMode: stage.openFreeMode()
        case .toDrop: break
        }
        let events = stage.pointer.events
        stage.press("U")
        stage.press("U")
        #expect(stage.pointer.events == events + (tap == .toDrop ? [.lastResort] : []))
        stage.release("U")
        stage.expectAtRest()
    }

    // MARK: Afterwards

    @Test("A check that comes too late leaves the next drag alone")
    func lateCheck() throws {
        let stage = DragKind.buttonKey.begin()
        let late = try #require(stage.timers.heldKeys.takeNext())
        stage.release("Space")
        stage.tap("Escape")
        stage.openFreeMode()
        stage.press("Space")
        late()
        stage.advance(by: .milliseconds(500))
        #expect(stage.pointer.heldButtons == [.primary] && stage.frame?.content == .freeMode)
        // The next drag still has its own checks.
        stage.hideRelease(of: "Space")
        stage.advance(by: .milliseconds(80))
        #expect(stage.pointer.events.last == .lastResort)
        stage.expectAtRest()
    }

    @Test("If the release of an Escape was hidden, the next Escape still ends a drag", arguments: [true, false])
    func earlierEscape(closedTheGrid: Bool) {
        let stage = RuntimeStage()
        if closedTheGrid { stage.openGrid() }
        #expect(stage.press("Escape") == (closedTheGrid ? .consume : .passThrough))
        stage.openFreeMode()
        stage.press("Space")
        #expect(stage.press("Escape") == .consume)
        #expect(stage.pointer.primitives == .click())
        stage.expectAtRest()
    }

    @Test("After an Escape that came while the button went up, the next Escape still closes the grid")
    func escapeDuringTheRelease() {
        let stage = DragKind.buttonKey.begin()
        stage.pointer.once(.posted, of: { $0.isCleanup }) {
            #expect(stage.meanwhile(.down("Escape")) == .passThrough)
        }
        // A password field gets the keyboard.
        stage.secureTypingIsOn.value = true
        stage.runtime.protectedInputDidBegin()
        stage.settle()
        #expect(stage.pointer.primitives == .click())

        stage.secureTypingIsOn.value = false
        stage.openGrid()
        #expect(stage.press("Escape") == .consume)
        stage.expectAtRest()
    }
}
