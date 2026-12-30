import Testing
@testable import ArpinoCore

/// Which key of the grid clicks, what it clicks and when. In the grid, a key acts when it is let go.
@Suite("Clicks of the grid")
struct GridClickTests {
    /// The spot of A, Y and H on the display of 1440 by 900 points.
    private let spot = DesktopPoint(x: 1384, y: 21)
    /// The middle of row A.
    private let middleOfRow = DesktopPoint(x: 720, y: 28)

    // MARK: Which click

    @Test("Each click key has its own click", arguments: [
        ("Space", PointerButton.primary, 1), ("Z", .primary, 2), ("X", .middle, 1),
    ])
    func clickKeys(key: String, button: PointerButton, count: Int) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", key)
        #expect(stage.pointer.primitives == .click(button, count: count, at: middleOfRow))
        stage.expectAtRest()
    }

    @Test("Return clicks the middle of what is chosen so far", arguments: [
        ([], DesktopPoint(x: 720, y: 450)),
        (["A"], DesktopPoint(x: 720, y: 28)),
        (["A", "S"], DesktopPoint(x: 135, y: 28)),
    ] as [([String], DesktopPoint)])
    func confirmKey(letters: [String], middle: DesktopPoint) {
        let stage = RuntimeStage()
        stage.openGrid()
        for letter in letters { stage.tap(letter) }
        stage.tap("Return")
        #expect(stage.pointer.primitives == .click(at: middle))
        stage.expectAtRest()
    }

    @Test("Page Down changes the button of the click, and V how often it clicks", arguments: [
        (["PageDown"], PointerButton.secondary, 1),
        (["PageDown", "PageDown"], .middle, 1),
        (["PageDown", "PageDown", "PageDown"], .back, 1),
        (["PageDown", "PageDown", "PageDown", "PageDown"], .forward, 1),
        (["PageDown", "PageDown", "PageDown", "PageDown", "PageDown"], .primary, 1),
        (["V"], .primary, 2),
        (["V", "V"], .primary, 3),
        (["V", "V", "V"], .primary, 1),
        (["PageDown", "V"], .secondary, 2),
    ])
    func chosenClick(keys: [String], button: PointerButton, count: Int) {
        let stage = RuntimeStage()
        stage.openGrid()
        for key in keys { stage.tap(key) }
        stage.tap("A", "Y", "H")
        #expect(stage.pointer.primitives == .click(button, count: count, at: spot))
        stage.expectAtRest()
    }

    @Test("Return does the chosen click", arguments: [
        ("PageDown", PointerButton.secondary, 1), ("V", .primary, 2),
    ])
    func confirmKeyDoesTheChosenClick(key: String, button: PointerButton, count: Int) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap(key, "A", "Return")
        #expect(stage.pointer.primitives == .click(button, count: count, at: middleOfRow))
    }

    @Test("A click key does its own click, whatever is chosen", arguments: ["PageUp", "PageDown", "V"])
    func clickKeyIgnoresTheChosenClick(key: String) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap(key, "A", "Space")
        #expect(stage.pointer.primitives == .click(at: middleOfRow))
    }

    // MARK: Move

    @Test("After Page Up, the last letter moves the pointer and presses no button")
    func move() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("PageUp")
        #expect(stage.frame?.action == .move)
        stage.tap("A", "Y")
        stage.press("H")
        #expect(stage.pointer.events.isEmpty)
        stage.release("H")
        #expect(stage.pointer.primitives == [.move(to: spot)])
        stage.expectAtRest()
    }

    @Test("After Page Up, Return moves the pointer to the middle of what is chosen so far", arguments: [
        ([], DesktopPoint(x: 720, y: 450)),
        (["A"], DesktopPoint(x: 720, y: 28)),
        (["A", "S"], DesktopPoint(x: 135, y: 28)),
    ] as [([String], DesktopPoint)])
    func moveWithConfirmKey(letters: [String], middle: DesktopPoint) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("PageUp")
        for letter in letters { stage.tap(letter) }
        stage.tap("Return")
        #expect(stage.pointer.primitives == [.move(to: middle)])
        stage.expectAtRest()
    }

    @Test("Page Up a second time brings back the click as it was")
    func clickAgain() {
        let stage = RuntimeStage()
        stage.openGrid()
        // A move has no button and no count, so Page Down and V do nothing in between.
        stage.tap("PageDown", "PageUp", "PageDown", "V", "PageUp", "A", "Y", "H")
        #expect(stage.pointer.primitives == .click(.secondary, at: spot))
    }

    @Test("After a nudge, the pointer moves to where the nudge ended", arguments: [
        ("H", DesktopPoint(x: 1384, y: 21)),
        // The middle of the cell A Y.
        ("Return", DesktopPoint(x: 1395, y: 28)),
    ])
    func moveAfterNudge(heldKey: String, start: DesktopPoint) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("PageUp", "A", "Y")
        stage.press(heldKey)
        stage.tap("ArrowRight", "ArrowRight", "ArrowDown")
        stage.release(heldKey)
        #expect(stage.pointer.primitives == [.move(to: DesktopPoint(x: start.x + 2, y: start.y + 1))])
    }

    @Test("Continuous Grid stays open after a move, too")
    func moveInContinuousGrid() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("PageUp", "B")
        stage.tap("A", "Y", "H")
        #expect(stage.frame?.stage == .fullGrid && stage.frame?.isContinuous == true)
        // There is no click yet that Tab could repeat, so the overlay does not offer it.
        #expect(stage.frame?.gridRepeatKeyName == nil)
        stage.tap("Tab")
        #expect(stage.pointer.primitives == [.move(to: spot)])

        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("Tab repeats the last click, not the move after it")
    func repeatAfterMove() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("PageDown", "B")
        stage.tap("A", "Y", "H")
        stage.tap("PageUp", "A", "S", "D")
        #expect(stage.frame?.gridRepeatKeyName == "Tab")

        stage.press("Tab")
        #expect(stage.frame?.gridRepeat?.action == .click(.secondary, .one))
        stage.release("Tab")
        let click = [PointerEffectPrimitive].click(.secondary, at: spot)
        #expect(stage.pointer.primitives == click + [.move(to: DesktopPoint(x: 146, y: 7))] + click)
    }

    // MARK: While the key is down

    /// The keys that can act in the grid. Each is pressed after the letters A and Y.
    enum ActingKey: String, CaseIterable {
        case lastLetter = "H", confirm = "Return", space = "Space", doubleClick = "Z"

        func press(on stage: RuntimeStage) {
            stage.openGrid()
            stage.tap("A", "Y")
            stage.press(rawValue)
        }
    }

    @Test("Escape while the key is down takes the click back", arguments: ActingKey.allCases)
    func escape(key: ActingKey) {
        let stage = RuntimeStage()
        key.press(on: stage)
        stage.tap("Escape")
        stage.release(key.rawValue)
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    @Test("While the key is down, no other key changes the click or acts itself", arguments: ActingKey.allCases)
    func otherKeys(key: ActingKey) {
        let stage = RuntimeStage()
        key.press(on: stage)
        let frame = stage.frame
        for other in ["PageUp", "PageDown", "V", "B", "Space", "Z", "X", "Return"] where other != key.rawValue {
            #expect(stage.press(other) == .consume)
            #expect(stage.release(other) == .consume)
        }
        #expect(stage.frame == frame && stage.pointer.events.isEmpty)
        stage.release(key.rawValue)
        #expect(stage.pointer.primitives.filter(\.isPress).count == (key == .doubleClick ? 2 : 1))
        stage.expectAtRest()
    }

    @Test("A shortcut while the key is down closes the grid without a click", arguments: ActingKey.allCases)
    func shortcut(key: ActingKey) {
        let stage = RuntimeStage()
        key.press(on: stage)
        #expect(stage.press("1", [.command]) == .passThrough)
        #expect(stage.frame == nil)
        stage.release("1", [.command])
        stage.release(key.rawValue)
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    // MARK: The overlay shows the spot first

    @Test("A click waits until its spot is on screen")
    func clickWaitsForTheOverlay() {
        let stage = stageWithClickThatWaits()
        #expect(stage.pointer.events.isEmpty && stage.phase == .modeOpen)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("A letter that is pressed while the click waits changes nothing", arguments: ["H", "J"])
    func letterWhileTheClickWaits(letter: String) {
        let stage = stageWithClickThatWaits()
        stage.tap(letter)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    /// What the person presses after a shortcut, while the spot is not on screen yet. None of it brings the click back.
    enum KeysAfterShortcut: CaseIterable {
        case none, otherLetter, sameLetter, sameLetterHeld, sameLetterAsShortcut

        func press(on stage: RuntimeStage) {
            switch self {
            case .none: break
            case .otherLetter: stage.tap("J")
            case .sameLetter: stage.tap("H")
            case .sameLetterHeld:
                stage.press("H")
                stage.send(.repeated("H"))
                stage.release("H")
            case .sameLetterAsShortcut:
                stage.press("H", [.command])
                stage.release("H", [.command])
            }
        }
    }

    @Test("A shortcut takes back a click that waits, and the menu says so once", arguments: KeysAfterShortcut.allCases)
    func shortcutWhileTheClickWaits(next: KeysAfterShortcut) {
        let stage = stageWithClickThatWaits()
        #expect(stage.press("1", [.command]) == .passThrough)
        stage.release("1", [.command])
        next.press(on: stage)
        stage.showFrames()
        #expect(stage.pointer.events.isEmpty)
        #expect(stage.status == .modeClosed(.clickCancelledByKey))
        stage.expectAtRest()

        stage.openGrid()
        stage.tap("A", "Y", "H")
        #expect(stage.pointer.primitives == .click(at: spot))
        #expect(stage.status == .ready)
    }

    @Test("While a click waits for the overlay, no key can change it any more", arguments: [
        "V", "PageDown", "PageUp", "B", "C", "Z", "Space", "Return", "Tab",
    ])
    func keyWhileTheClickWaits(key: String) {
        let stage = stageWithClickThatWaits(), frame = stage.frame
        #expect(stage.press(key) == .consume)
        #expect(stage.release(key) == .consume)
        #expect(stage.frame == frame)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    // MARK: Nothing to click with

    @Test("While clicks are off, every key only shows the spot", arguments: ActingKey.allCases)
    func clicksOff(key: ActingKey) {
        let stage = RuntimeStage(clicksAreOn: false)
        key.press(on: stage)
        stage.release(key.rawValue)
        #expect(stage.frame?.stage == .resolved && stage.pointer.requests.isEmpty)
        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("If macOS no longer takes clicks, the grid closes")
    func outputIsGone() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.pointer.isOpen = false
        stage.tap("A", "Y", "H")
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    @Test("If a step of a click fails, the grid closes and no button stays down", arguments: 0..<5)
    func failedStep(step: Int) {
        let stage = RuntimeStage()
        stage.openGrid()
        // A double click has five steps: the move, and two times press and release.
        let count = Locked(0)
        stage.pointer.decide { event in
            guard !event.isCleanup else { return .arrives }
            return count.update { $0 += 1; return $0 } == step + 1 ? .isRefused : .arrives
        }
        stage.tap("A", "Z")
        let all = [PointerEffectPrimitive].click(count: 2, at: middleOfRow)
        // If a release was refused, Arpino has let go of the button in another way.
        let isRelease = all[step].isRelease
        #expect(stage.pointer.primitives == all.prefix(step) + (isRelease ? [.buttonUp(.primary)] : []))
        #expect(stage.pointer.events.last?.isCleanup == (step == 0 ? nil : isRelease))
        // The menu says it if the pointer stays where it was, or if only one of the two clicks was made.
        let closed: RuntimeStatus = switch step {
        case 0: .modeClosed(.pointerDidNotMove)
        case 2, 3: .modeClosed(.clickWasCutShort)
        default: .ready
        }
        #expect(stage.status == closed)
        stage.expectAtRest()
    }

    // MARK: After the click

    @Test("After a click, Arpino is ready before the overlay hides, and the menu says it after that")
    func readyBeforeTheOverlayHides() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        let before = stage.statuses
        stage.screen.beforeHide.once {
            #expect(stage.phase == .ready && stage.frame != nil && stage.statuses == before)
        }
        stage.release("H")
        #expect(stage.screen.beforeHide.runs == 1)
        #expect(stage.frame == nil && stage.statuses == before + [.ready])
    }

    // MARK: Helpers

    /// The letters are typed and let go, but the overlay has not shown the spot yet.
    private func stageWithClickThatWaits() -> RuntimeStage {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.holdFrames()
        stage.tap("H")
        return stage
    }
}
