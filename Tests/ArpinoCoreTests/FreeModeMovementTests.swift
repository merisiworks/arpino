import Testing
@testable import ArpinoCore

/// The pointer starts at (100, 100). In most tests it moves 6 points in each step of 10 milliseconds, without the slow
/// start.
@Suite("Moving the pointer in Free Mode")
struct FreeModeMovementTests {
    // MARK: Which way

    @Test("The pointer moves as long as a direction key is held")
    func holding() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(30))
        stage.release("D")
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.moves.map(\.x) == [106, 112, 118])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("Two direction keys move the pointer diagonally, as fast as one key alone", arguments: [
        (["W"], 100, 40), (["A"], 40, 100), (["S"], 100, 160), (["D"], 160, 100),
        // A diagonal of 60 points is 42.4 points wide and high.
        (["W", "D"], 142, 58), (["A", "S"], 58, 142),
    ] as [([String], Double, Double)])
    func directions(keys: [String], x: Double, y: Double) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in keys { stage.press(key) }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.location == DesktopPoint(x: x, y: y))
    }

    @Test("Two opposite keys hold the pointer still")
    func oppositeKeys() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("A")
        stage.press("D")
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.requests.isEmpty)
        stage.release("A")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100)])
    }

    @Test("The settings decide which keys move the pointer")
    func ownKeys() throws {
        let stage = RuntimeStage(try .testing([
            "freeMode.easeInMilliseconds": 0, "freeMode.keys.right": "H", "freeMode.keys.fast2x": "O",
        ]))
        stage.openFreeMode()
        #expect(stage.press("H") == .consume && stage.press("O") == .consume)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 112, y: 100)])
        #expect(stage.press("D") == .passThrough && stage.press("K") == .passThrough)
    }

    @Test("The overlay shows the held keys")
    func overlay() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.press("K")
        #expect(stage.frame?.freeMode?.keys.heldDirections == [.right])
        #expect(stage.frame?.freeMode?.keys.heldSpeedModifiers == [.fast2])
        stage.release("D")
        stage.release("K")
        #expect(stage.frame?.freeMode?.keys == FreeModeHeldKeys())
    }

    @Test("While clicks are off, the keys change only the overlay")
    func clicksOff() {
        let stage = RuntimeStage(.steady, clicksAreOn: false)
        stage.openFreeMode()
        stage.press("D")
        stage.press("Comma")
        stage.advance(by: .milliseconds(100))
        #expect(stage.frame?.freeMode?.keys.heldDirections == [.right])
        #expect(stage.pointer.requests.isEmpty && stage.pointer.location == DesktopPoint(x: 100, y: 100))
    }

    // MARK: How fast

    @Test("A speed key makes the pointer slower or faster, and of several the fastest counts", arguments: [
        ([], 60), (["J"], 15), (["K"], 120), (["L"], 240), (["Semicolon"], 480), (["J", "L", "K"], 240),
    ] as [([String], Double)])
    func speedKeys(keys: [String], distance: Double) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in keys { stage.press(key) }
        stage.press("D")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.location == DesktopPoint(x: 100 + distance, y: 100))
    }

    @Test("The pointer moves at a new speed from the moment of its key")
    func newSpeed() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(5))
        stage.press("K")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.map(\.x) == [112])
    }

    @Test("The pointer starts slowly and reaches its speed after a quarter of a second")
    func slowStart() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(250))
        #expect(stage.pointer.location?.x == 175, "half of what the full speed gives")
        stage.advance(by: .milliseconds(250))
        #expect(stage.pointer.location?.x == 325)
    }

    @Test("A new direction starts slowly again")
    func newDirectionStartsAgain() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(250))
        stage.release("D")
        stage.press("S")
        stage.advance(by: .milliseconds(100))
        // 100 of 250 milliseconds: from 0 to 240 points per second.
        #expect(stage.pointer.location == DesktopPoint(x: 175, y: 112))
    }

    @Test("A speed key does not start slowly again, with or without an item", arguments: [false, true])
    func newSpeedKeepsPace(isDrag: Bool) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        if isDrag { stage.press("Space") }
        stage.press("D")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.location?.x == 112)
        stage.press("K")
        stage.advance(by: .milliseconds(150))
        // From 480 to 1,200 points per second.
        #expect(stage.pointer.location?.x == 238)
    }

    @Test("A step may take a little time without slowing the pointer down", arguments: [
        // As far as without the delay.
        (3, 60),
        // These steps take longer than the time between two of them. The next one then comes 10 milliseconds later, and
        // the pointer does not jump to make up for it.
        (10, 30), (50, 12),
    ])
    func slowAnswers(milliseconds: Int, distance: Double) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.everyPointerReadTakes(.milliseconds(milliseconds))
        stage.advance(by: .milliseconds(100))
        stage.beforePointerRead.clear()
        #expect(stage.pointer.location?.x == 100 + distance)
    }

    @Test("After a moment in which the Mac was busy, the pointer does not jump")
    func busyMac() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.clock.update { $0 += Duration.milliseconds(200).nanoseconds }
        stage.advance(by: .zero)
        #expect(stage.pointer.moves.map(\.x) == [130], "50 milliseconds are the longest step")
    }

    @Test("The time until the overlay shows the key moves nothing")
    func timeBeforeFrame() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.screen.holdAnswers()
        stage.press("D")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.requests.isEmpty)
        stage.screen.answerAll()
        stage.settle()
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.map(\.x) == [106])
    }

    @Test("While the overlay is late with another key, the pointer stands still, and it does not catch up later")
    func timeBeforeNextFrame() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.press("Comma")
        stage.advance(by: .milliseconds(20))
        #expect(stage.pointer.moves.map(\.x) == [106])
        stage.screen.holdAnswers()
        stage.release("Comma")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.moves.map(\.x) == [106])
        stage.screen.answerAll()
        stage.settle()
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.map(\.x) == [106, 112])
    }

    // MARK: Whole points

    @Test("The pointer stays on whole points, and a slow one waits until it has moved so far", arguments: [false, true])
    func wholePoints(whileButtonIsHeld: Bool) throws {
        // 25 points per second are a quarter of a point in each step.
        let stage = RuntimeStage(try .testing(["freeMode.easeInMilliseconds": 0, "freeMode.speed": 25]))
        stage.openFreeMode()
        if whileButtonIsHeld { stage.press("Space") }
        stage.press("D")
        stage.press("S")
        stage.release("S")
        stage.advance(by: .milliseconds(80))
        #expect(stage.pointer.moves == [DesktopPoint(x: 101, y: 100), DesktopPoint(x: 102, y: 100)])
    }

    @Test("What is less than a point is lost when the direction changes")
    func restIsLost() throws {
        let stage = RuntimeStage(try .testing(["freeMode.easeInMilliseconds": 0, "freeMode.speed": 25]))
        stage.openFreeMode()
        for _ in 1...10 {
            // A quarter of a point each time.
            stage.press("D")
            stage.advance(by: .milliseconds(10))
            stage.release("D")
        }
        #expect(stage.pointer.requests.isEmpty)
    }

    // MARK: Where the pointer is

    @Test("If the mouse moves the pointer, the next step begins there and ends on a whole point")
    func mouse() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.pointer.location = DesktopPoint(x: 500.25, y: 300)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 506, y: 300))
    }

    @Test("At the edge of the display the pointer slides along, and it can leave the edge at once")
    func edge() {
        let stage = RuntimeStage(.steady)
        stage.pointer.location = DesktopPoint(x: 1436, y: 100)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(30))
        #expect(stage.pointer.moves == [DesktopPoint(x: 1439, y: 100)], "the last point of the display")
        stage.press("S")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 1439, y: 104))
        stage.release("S")
        stage.release("D")
        stage.press("A")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 1433, y: 104))
    }

    @Test("Free Mode closes and says why if the pointer is no longer on its display", arguments: [
        // macOS does not say where it is, or it is somewhere else.
        nil, DesktopPoint(x: 1440, y: 100), DesktopPoint(x: 100, y: -1),
    ] as [DesktopPoint?])
    func pointerIsElsewhere(point: DesktopPoint?) {
        let stage = RuntimeStage(.steady, displays: .twoDisplays)
        stage.openFreeMode()
        stage.press("D")
        #expect(stage.frame?.content == .freeMode)
        stage.pointer.location = point
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.requests.isEmpty)
        #expect(stage.status == (point == nil ? .ready : .modeClosed(.pointerOnOtherDisplay)))
        stage.expectAtRest()
    }
}

private extension RuntimeStage {
    /// Until the hook is cleared, macOS needs this long each time to say where the pointer is.
    func everyPointerReadTakes(_ duration: Duration) {
        beforePointerRead.once { [self] in
            clock.update { $0 += duration.nanoseconds }
            everyPointerReadTakes(duration)
        }
    }
}
