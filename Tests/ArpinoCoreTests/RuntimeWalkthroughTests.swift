import Testing
@testable import ArpinoCore

/// Every mode once, from the key that opens it to the last event, in the way a person uses it. Start here to see how
/// the parts work together. Everything that can go differently has its own tests.
@Suite("A walk through every mode")
struct RuntimeWalkthroughTests {
    /// The middle of row A, column Y and spot H on the display of 1440 by 900 points.
    private let spot = DesktopPoint(x: 1384, y: 21)

    // MARK: The grid

    @Test("Three letters click a spot. The last one clicks when it is let go")
    func grid() {
        let stage = RuntimeStage()
        stage.openGrid()
        #expect(stage.phase == .modeOpen && stage.frame?.stage == .fullGrid)

        stage.tap("A", "Y")
        #expect(stage.frame?.stage == .cellSelected)
        stage.press("H")
        #expect(stage.frame?.content == .grid(.resolved) && stage.pointer.events.isEmpty)
        stage.release("H")

        #expect(stage.pointer.primitives == [.move(to: spot), .buttonDown(.primary), .buttonUp(.primary)])
        stage.expectAtRest()
    }

    @Test("Space clicks the middle of what is chosen so far")
    func gridWithSpace() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Space")
        #expect(stage.pointer.primitives
            == [.move(to: DesktopPoint(x: 720, y: 28)), .buttonDown(.primary), .buttonUp(.primary)])
        stage.expectAtRest()
    }

    @Test("Escape closes the grid, and nothing happens")
    func escape() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.tap("Escape")
        stage.release("H")
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    @Test("If the last letter stays down, the arrow keys move the spot before the click")
    func nudge() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.tap("ArrowRight", "ArrowRight", "ArrowDown")
        #expect(stage.frame?.content == .nudge)
        stage.release("H")
        #expect(stage.pointer.moves == [DesktopPoint(x: spot.x + 2, y: spot.y + 1)])
        stage.expectAtRest()
    }

    @Test("Continuous Grid stays open after each click, and Tab repeats the last one")
    func continuousGrid() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B")
        stage.tap("A", "Y", "H")
        #expect(stage.frame?.stage == .fullGrid && stage.frame?.isContinuous == true)
        stage.tap("Tab")
        #expect(stage.pointer.moves == [spot, spot] && stage.pointer.events.count == 6)

        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("Two taps of the opening key open the grid of the front window")
    func windowGrid() throws {
        let stage = RuntimeStage(.testing.withTaps(grid: .oneCommandTap))
        let window = try stage.openWindowGrid()
        #expect(stage.frame?.geometry.scope == .window)
        stage.tap("A", "A", "A")
        // The window begins at (100, 100) and is half as large as the display each way, so its grid has 8 columns and 8
        // rows.
        let first = DesktopPoint(x: 111, y: 107)
        #expect(window.checkedPoints == [first])
        #expect(stage.pointer.moves == [first])
        stage.expectAtRest()
    }

    // MARK: Free Mode

    @Test("In Free Mode, keys move the pointer, scroll and click")
    func freeMode() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        #expect(stage.frame?.content == .freeMode)

        // 600 points per second. The first quarter of a second counts half, because the speed rises evenly until then.
        stage.press("D")
        stage.advance(by: .seconds(1))
        stage.release("D")
        #expect(stage.pointer.location == DesktopPoint(x: 625, y: 100))

        stage.tap("Comma")
        #expect(stage.pointer.lineScrolls == [PointerLineScrollDelta(horizontal: 0, vertical: -3)])

        stage.tap("Space")
        #expect(stage.pointer.primitives.suffix(2) == [.buttonDown(.primary), .buttonUp(.primary)])
        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("Ten seconds without a key close Free Mode")
    func freeModeClosesByItself() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.advance(by: .milliseconds(9_999))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        stage.expectAtRest()
    }

    // MARK: The drag key

    @Test("The drag key picks up the item at one spot and drops it at another one")
    func dragKey() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("U")
        stage.tap("A", "Y", "H")
        #expect(stage.frame?.dragPhase == "Item selected")
        #expect(stage.pointer.events.isEmpty)

        stage.tap("U")
        #expect(stage.frame?.dragPhase == "Holding the item")
        #expect(stage.pointer.moves.first == spot && stage.pointer.heldButtons == [.primary])

        stage.tap("E", "A", "A")
        #expect(stage.pointer.location == DesktopPoint(x: 11, y: 682) && stage.pointer.heldButtons == [.primary])
        stage.tap("U")
        #expect(stage.pointer.primitives.last == .buttonUp(.primary))
        stage.expectAtRest()
    }

    // MARK: Quick Mode

    @Test("Quick Mode clicks the control whose label is typed")
    func quickMode() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        let label = try #require(stage.frame?.quickMode?.hints.first?.text)
        for letter in label { stage.tap(String(letter)) }
        #expect(stage.frame?.quickMode?.hints.first?.selected == true)

        stage.tap("Space")
        let button = try #require(stage.controls.checks.last).control.advisoryActionPoint
        #expect(stage.pointer.events.isEmpty)
        // The app says that the button is still there.
        try stage.confirmControl()
        #expect(stage.pointer.primitives == [.move(to: button), .buttonDown(.primary), .buttonUp(.primary)])
        stage.expectAtRest()
    }

    // MARK: Guided

    @Test("Guided finds a control near the spot, shows it, and clicks it with the next key")
    func guided() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y", "H")
        let button = DesktopPoint(x: 1390, y: 24)
        try #require(stage.guided.searches.last).find(DesktopRect(x: 1380, y: 14, width: 20, height: 20), at: button)
        stage.settle()
        #expect(stage.frame?.guidance?.state == .proposed && stage.pointer.events.isEmpty)

        stage.tap("Space")
        try #require(stage.guided.checks.last).confirm()
        stage.settle()
        #expect(stage.pointer.primitives == [.move(to: button), .buttonDown(.primary), .buttonUp(.primary)])
        stage.expectAtRest()
    }

    @Test("If a cell has only one control, the pointer goes there by itself")
    func guidedMove() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        stage.tap("A", "Y")
        let button = DesktopPoint(x: 1390, y: 24)
        let search = try #require(stage.guided.cellSearches.last)
        search.find(DesktopRect(x: 1380, y: 14, width: 20, height: 20), at: button)
        stage.settle()
        try #require(stage.guided.checks.last).confirm()
        stage.settle()
        #expect(stage.pointer.primitives == [.move(to: button)])

        stage.tap("Space")
        try #require(stage.guided.checks.last).confirm()
        stage.settle()
        #expect(stage.pointer.primitives
                == [.move(to: button), .move(to: button), .buttonDown(.primary), .buttonUp(.primary)])
        stage.expectAtRest()
    }

    // MARK: When something is wrong

    @Test("While clicks are off, the grid shows where it would click")
    func clicksOff() {
        let stage = RuntimeStage(clicksAreOn: false)
        stage.openGrid()
        stage.tap("A", "Y", "H")
        #expect(stage.frame?.reticle != nil && stage.pointer.requests.isEmpty)
        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("If the main thread hangs, Arpino lets go of the keyboard and says so")
    func mainThreadHangs() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.mainThreadHangs.value = true
        stage.advance(by: .milliseconds(1_200))
        #expect(stage.frame == nil && stage.status == .unavailable(.runtimeHeartbeatStalled))
        #expect(stage.press("A") == .passThrough)
    }

    @Test("While a password is typed, nothing is clicked and no mode opens")
    func secureTyping() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.secureTypingIsOn.value = true
        stage.release("H")
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()

        stage.openGrid()
        #expect(stage.frame == nil && stage.phase == .ready)
    }
}
