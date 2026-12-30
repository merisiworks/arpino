import Testing
@testable import ArpinoCore

/// The way of an item that the drag key holds. Most apps begin a drag only after the pointer has moved a little, so
/// three small moves follow the press, and then the item goes back to its place. Many apps look at the item only while
/// it moves, so it goes to a destination in two moves: almost there, and then there.
@Suite("How the drag key moves an item")
struct DragKeyMovementTests {
    /// The spot of A, Y and H. There, a drag kind of the grid picks its item up.
    private let item = DesktopPoint(x: 1384, y: 21)
    /// The spot of A, S and D.
    private let destination = DesktopPoint(x: 146, y: 7)

    // MARK: Three small moves

    @Test("A pickup goes to the item, presses the button, moves a little, and goes back after 50 ms")
    func pickup() {
        let stage = DragKind.toggle.pickUp()
        let pickup: [PointerEffectPrimitive] = [
            .move(to: item), .buttonDown(.primary), .move(to: DesktopPoint(x: 1382, y: 21)),
            .move(to: DesktopPoint(x: 1380, y: 21)), .move(to: DesktopPoint(x: 1376, y: 21)),
        ]
        stage.advance(by: .milliseconds(49))
        #expect(stage.pointer.primitives == pickup)
        stage.advance(by: .milliseconds(1))
        #expect(stage.pointer.primitives == pickup + [.move(to: item)])
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.primitives == pickup + [.move(to: item)])
    }

    @Test("The small moves go to the side with more room", arguments: [
        (DesktopPoint(x: 0, y: 0), [2, 4, 8]), (DesktopPoint(x: 10, y: 10), [12, 14, 18]),
        (DesktopPoint(x: 11, y: 10), [9, 7, 3]), (DesktopPoint(x: 19, y: 19), [17, 15, 11]),
        // They begin at the nearest whole point of the frame.
        (DesktopPoint(x: 0.25, y: 0), [2, 4, 8]), (DesktopPoint(x: 19.75, y: 0), [17, 15, 11]),
    ] as [(DesktopPoint, [Double])])
    func sideWithRoom(item: DesktopPoint, xs: [Double]) {
        let frame = DesktopRect(x: 0, y: 0, width: 20, height: 20)
        #expect(DragPath.pickup(from: item, in: frame) == xs.map { DesktopPoint(x: $0, y: item.y) })
    }

    @Test("If there is no room on either side, the small moves go down or up", arguments: [
        (2, [4, 6, 10]), (18, [16, 14, 10]),
    ] as [(Double, [Double])])
    func noRoomBeside(y: Double, ys: [Double]) {
        let frame = DesktopRect(x: 0, y: 0, width: 1, height: 20)
        #expect(DragPath.pickup(from: DesktopPoint(x: 0, y: y), in: frame) == ys.map { DesktopPoint(x: 0, y: $0) })
    }

    @Test("The small moves stay in a frame that begins between two points or left of the main display", arguments: [
        (DesktopRect(x: 0.2, y: 0.2, width: 20.6, height: 20.6), DesktopPoint(x: 1.1, y: 1), [3, 5, 9]),
        (DesktopRect(x: -20, y: -10, width: 20, height: 20), DesktopPoint(x: -1, y: -10), [-3, -5, -9]),
    ] as [(DesktopRect, DesktopPoint, [Double])])
    func otherFrames(frame: DesktopRect, item: DesktopPoint, xs: [Double]) {
        #expect(DragPath.pickup(from: item, in: frame) == xs.map { DesktopPoint(x: $0, y: item.y) })
    }

    @Test("There is no pickup in a frame that is too small, and none outside of it", arguments: [
        (DesktopRect(x: 0, y: 0, width: 8, height: 8), DesktopPoint(x: 0, y: 0)),
        (DesktopRect(x: 0, y: 0, width: 0, height: 20), DesktopPoint(x: 0, y: 0)),
        (DesktopRect(x: 0, y: 0, width: 20, height: 20), DesktopPoint(x: 20, y: 0)),
        (DesktopRect(x: 0, y: 0, width: 20, height: 20), DesktopPoint(x: Double.nan, y: 0)),
        (DesktopRect(x: Double.infinity, y: 0, width: 20, height: 20), DesktopPoint(x: 0, y: 0)),
    ])
    func noPath(frame: DesktopRect, item: DesktopPoint) {
        #expect(DragPath.pickup(from: item, in: frame) == nil)
    }

    @Test("An item at the edge of the display moves away from the edge")
    func itemAtTheEdge() {
        let stage = RuntimeStage()
        stage.pointer.location = DesktopPoint(x: 1439.9, y: 20)
        stage.openFreeMode()
        stage.tap("U")
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.moves == [1439.9, 1437, 1435, 1431, 1439.9].map { DesktopPoint(x: $0, y: 20) })
    }

    // MARK: The way back

    @Test("If the person lets go right after the pickup, the item is where it was", arguments: DragKind.withDragKey)
    func dropDuringThePause(kind: DragKind) throws {
        let stage = kind.pickUp()
        let place = try #require(stage.pointer.moves.first)
        #expect(stage.pointer.location != place && stage.frame?.dragPhase == "Holding the item")
        if kind == .hold || kind == .holdInFreeMode { stage.release("U") } else { stage.tap("U") }
        #expect(stage.pointer.primitives.suffix(2) == [.move(to: place), .buttonUp(.primary)])
        stage.expectAtRest()
    }

    @Test("If a destination is chosen before the pause ends, the item goes there at once", arguments: [
        (["A", "S", "D"], DesktopPoint(x: 146, y: 7)), (["ArrowRight"], DesktopPoint(x: 1385, y: 21)),
    ] as [([String], DesktopPoint)])
    func destinationDuringThePause(keys: [String], place: DesktopPoint) throws {
        let stage = DragKind.toggle.pickUp()
        let moves = stage.pointer.moves, last = try #require(moves.last)
        for key in keys { stage.tap(key) }
        let way = moves + DragPath.arrival(at: place, from: last)
        #expect(stage.pointer.moves == way)
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.moves == way && stage.pointer.heldButtons == [.primary])
    }

    @Test("An arrow key counts from the place of the item, also while the drag key is down and during the pickup",
          arguments: [DragKind.toggle, .toggleInFreeMode], [nil, 0, 1, 2, 3, 4, 5])
    func arrowKeyDuringThePickup(kind: DragKind, step: Int?) throws {
        let stage = RuntimeStage()
        if kind == .toggle {
            stage.openGrid()
            stage.tap("U", "A", "Y", "H")
        } else {
            stage.openFreeMode()
        }
        stage.press("U")
        // During the move to the item, the press, a small move or the way back.
        if let step {
            stage.pointer.once(.posted, ofEvent: step) { stage.typeMeanwhile("ArrowDown", "ArrowDown") }
        } else {
            stage.tap("ArrowDown", "ArrowDown")
        }
        stage.release("U")
        stage.advance(by: .milliseconds(50))
        let place = try #require(stage.pointer.moves.first)
        #expect(stage.pointer.location == DesktopPoint(x: place.x, y: place.y + 2))
        #expect(stage.pointer.heldButtons == [.primary])
    }

    @Test("A letter that chooses no destination yet does not stop the way back")
    func letterDuringThePause() {
        let stage = DragKind.toggle.pickUp()
        stage.tap("S")
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.location == item && stage.frame?.stage == .rowSelected)
    }

    @Test("If the overlay is late, the item goes back as soon as it is there")
    func lateFrameDuringThePause() {
        let stage = DragKind.toggle.pickUp()
        let moves = stage.pointer.moves
        stage.holdFrames()
        stage.tap("S")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.moves == moves)
        stage.showFrames()
        #expect(stage.pointer.moves == moves + [item])
    }

    @Test("Escape during the pause ends the drag, and the next pickup has a pause of its own")
    func escapeDuringThePause() {
        let stage = DragKind.toggle.pickUp()
        stage.advance(by: .milliseconds(30))
        stage.tap("Escape")
        #expect(stage.pointer.heldButtons.isEmpty && stage.frame == nil)
        stage.openGrid()
        stage.tap("U", "A", "Y", "H", "U")
        let moves = stage.pointer.moves
        stage.advance(by: .milliseconds(49))
        #expect(stage.pointer.moves == moves)
        stage.advance(by: .milliseconds(1))
        #expect(stage.pointer.moves == moves + [item])
    }

    // MARK: Two moves to a destination

    @Test("An item goes almost to its destination and then to it")
    func twoMoves() {
        let stage = DragKind.toggle.begin()
        let moves = stage.pointer.moves
        stage.tap("A", "S", "D")
        let way = DragPath.arrival(at: destination, from: item)
        #expect(way.count == 2 && stage.pointer.moves == moves + way)
        // The same destination again is only one move, to the same point.
        stage.tap("A", "S", "D")
        #expect(stage.pointer.moves == moves + way + [destination])
    }

    @Test("The first move ends one point before the destination, on the side from which the item comes", arguments: [
        (DesktopPoint(x: 580, y: 380), DesktopPoint(x: 579, y: 379)),
        (DesktopPoint(x: 580, y: 340), DesktopPoint(x: 579, y: 339.5)),
        (DesktopPoint(x: 420, y: 260), DesktopPoint(x: 421, y: 260.5)),
        (DesktopPoint(x: 500, y: 290), DesktopPoint(x: 500, y: 291)),
    ])
    func arrival(destination: DesktopPoint, before: DesktopPoint) {
        #expect(DragPath.arrival(at: destination, from: DesktopPoint(x: 500, y: 300)) == [before, destination])
    }

    @Test("If the item is one point away or less, there is only one move", arguments: [
        DesktopPoint(x: 500, y: 300), DesktopPoint(x: 501, y: 300), DesktopPoint(x: 499.5, y: 301),
        DesktopPoint(x: 501, y: 299),
    ])
    func nearDestination(destination: DesktopPoint) {
        #expect(DragPath.arrival(at: destination, from: DesktopPoint(x: 500, y: 300)) == [destination])
    }

    // MARK: Steering with Free Mode

    @Test("M steers the item with the keys of Free Mode, and G goes back to the grid", arguments: [
        DragKind.toggle, .hold,
    ])
    func steer(kind: DragKind) {
        let stage = kind.begin()
        stage.tap("M")
        #expect(stage.frame?.content == .freeMode && stage.frame?.dragPhase == "Holding the item")
        stage.press("A")
        stage.advance(by: .milliseconds(20))
        stage.release("A")
        #expect(stage.pointer.location == DesktopPoint(x: 1372, y: 21))
        stage.tap("G")
        #expect(stage.frame?.content != .freeMode && stage.frame?.dragPhase == "Holding the item")

        stage.tap("A", "S", "D")
        let way = DragPath.arrival(at: destination, from: DesktopPoint(x: 1372, y: 21))
        #expect(stage.pointer.moves.suffix(2) == way[...])
        #expect(stage.pointer.primitives.filter { $0.isPress || $0.isRelease } == [.buttonDown(.primary)])
    }

    @Test("If the last letter is still down when M comes, the item goes to its spot first")
    func letterIsDownWhenMComes() {
        let stage = DragKind.toggle.begin()
        let moves = stage.pointer.moves
        stage.tap("A", "S")
        stage.press("D")
        stage.tap("M")
        // D is also a movement key, but it went down as a letter of the grid.
        stage.advance(by: .milliseconds(50))
        stage.release("D")
        #expect(stage.pointer.moves == moves + DragPath.arrival(at: destination, from: item))
        #expect(stage.frame?.content == .freeMode && stage.frame?.dragPhase == "Holding the item")
    }

    @Test("Before the item is held, M does nothing")
    func steerTooEarly() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("U", "A", "Y", "H")
        let frame = stage.frame
        #expect(stage.press("M") == .consume)
        stage.release("M")
        #expect(stage.frame == frame)
    }

    @Test("An item that is steered stops at the edge of the display and can come back")
    func edge() {
        let stage = RuntimeStage(.steady)
        stage.pointer.location = DesktopPoint(x: 13, y: 100)
        stage.openFreeMode()
        stage.tap("U")
        stage.advance(by: .milliseconds(50))
        let moves = stage.pointer.moves
        stage.press("A")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.moves == moves + [7, 1, 0].map { DesktopPoint(x: $0, y: 100) })
        stage.release("A")
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 6, y: 100) && stage.pointer.heldButtons == [.primary])
    }

    @Test("An item that is steered slowly adds up the parts of a point")
    func slowSteering() throws {
        let stage = RuntimeStage(try .testing(
            ["freeMode.speed": 25, "freeMode.easeInMilliseconds": 0]))
        stage.openFreeMode()
        stage.tap("U")
        stage.advance(by: .milliseconds(50))
        let moves = stage.pointer.moves
        stage.press("D")
        // A quarter of a point in each step. The pointer stands only on whole points.
        stage.advance(by: .milliseconds(80))
        #expect(stage.pointer.moves == moves + [101, 102].map { DesktopPoint(x: $0, y: 100) })
    }

    @Test("While the item is steered, the arrow keys still move it by exact steps", arguments: [
        DragKind.toggleInFreeMode, .holdInFreeMode,
    ])
    func exactSteps(kind: DragKind) {
        let stage = kind.begin()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.release("D")
        stage.tap("ArrowRight", "ArrowRight")
        stage.press("ArrowDown", [.shift])
        stage.send(.repeated("ArrowDown", [.shift]))
        stage.release("ArrowDown")
        let end = DesktopPoint(x: 108, y: 120)
        #expect(stage.pointer.location == end && stage.frame?.content == .freeMode)
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.pointer.heldButtons == [.primary])
        if kind == .holdInFreeMode { stage.release("U") } else { stage.tap("U") }
        #expect(stage.pointer.location == end)
        stage.expectAtRest()
    }

    @Test("A step that comes while the item moves begins where that move ends, and then the item goes on",
          arguments: FakePointer.Moment.allCases)
    func exactStepDuringAMove(moment: FakePointer.Moment) {
        let stage = DragKind.toggleInFreeMode.begin()
        stage.press("D")
        stage.pointer.once(moment) { stage.typeMeanwhile("ArrowDown") }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.suffix(2) == [DesktopPoint(x: 106, y: 100), DesktopPoint(x: 106, y: 101)])
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 112, y: 101))
    }

    @Test("After the pickup, the item starts as slowly as a pointer that stood still")
    func speedAfterThePickup() throws {
        /// With the default settings, a movement key reaches its full speed after 250 ms.
        func distance(after time: Duration, thenPicksUp: Bool) throws -> Double {
            let stage = RuntimeStage()
            stage.openFreeMode()
            stage.press("D")
            stage.advance(by: time)
            if thenPicksUp {
                stage.tap("U")
                stage.advance(by: .milliseconds(50))
            }
            let start = try #require(stage.pointer.location)
            stage.advance(by: .milliseconds(50))
            return try #require(stage.pointer.location).x - start.x
        }
        let fromRest = try distance(after: .zero, thenPicksUp: false)
        #expect(try distance(after: .milliseconds(300), thenPicksUp: true) == fromRest)
        #expect(try distance(after: .milliseconds(300), thenPicksUp: false) > fromRest)
    }

    @Test("An item that is steered stops when the drag key goes down, and drops there when the key comes up")
    func stopsForTheDrop() {
        let stage = DragKind.toggleInFreeMode.begin()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.press("U")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.location == DesktopPoint(x: 106, y: 100) && stage.pointer.heldButtons == [.primary])
        stage.release("U")
        #expect(stage.pointer.location == DesktopPoint(x: 106, y: 100))
        stage.expectAtRest()
    }

    @Test("A movement or speed key that changes during the tap does not keep a steered item from dropping",
          arguments: [KeyEvent.up("D"), .down("A"), .down("J")])
    func otherKeyDuringTheDrop(key: KeyEvent) {
        let stage = DragKind.toggleInFreeMode.begin()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.press("U")
        stage.send(key)
        stage.release("U")
        #expect(stage.pointer.location == DesktopPoint(x: 106, y: 100) && stage.pointer.heldButtons.isEmpty)
        stage.expectAtRest()
    }

    @Test("If the drag key is tapped while a move is on its way, the item drops after that move")
    func dropDuringAMove() {
        let stage = DragKind.toggleInFreeMode.begin()
        stage.press("D")
        stage.pointer.once(.posted) {
            stage.runtime.tap("U")
            #expect(stage.pointer.heldButtons == [.primary])
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 106, y: 100) && stage.pointer.heldButtons.isEmpty)
        stage.expectAtRest()
    }

    @Test("A steered item drops, although the overlay does not show the last key yet")
    func dropBeforeTheFrame() {
        let stage = DragKind.toggleInFreeMode.begin()
        stage.holdFrames()
        stage.press("D")
        stage.tap("U")
        stage.showFrames()
        #expect(stage.pointer.location == DesktopPoint(x: 100, y: 100) && stage.pointer.heldButtons.isEmpty)
        stage.expectAtRest()
    }

    @Test("If G comes while a move is on its way, the item stays held, and the next letters choose where it goes")
    func gridKeyDuringAMove() {
        let stage = DragKind.toggleInFreeMode.begin()
        stage.press("D")
        stage.pointer.once(.preparing) { #expect(stage.meanwhile(.down("G")) == .consume) }
        stage.advance(by: .milliseconds(10))
        #expect(stage.frame?.content != .freeMode)
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.pointer.heldButtons == [.primary])
        stage.release("G")
        stage.release("D")
        stage.tap("A", "S", "D")
        #expect(stage.pointer.location == destination)
    }

    @Test("If the movement key comes up before a move is posted, the item stays where it is, and the drag goes on",
          arguments: [DragKind.toggleInFreeMode, .holdInFreeMode])
    func movementKeyComesUp(kind: DragKind) {
        let stage = kind.begin()
        let moves = stage.pointer.moves
        stage.press("D")
        stage.pointer.once(.preparing) { #expect(stage.meanwhile(.up("D")) == .consume) }
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.moves == moves && stage.frame?.dragPhase == "Holding the item")
        stage.press("A")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 94, y: 100) && stage.pointer.heldButtons == [.primary])
    }

    @Test("While an item is held, Free Mode has no time limit")
    func noTimeLimit() {
        let stage = DragKind.toggleInFreeMode.begin()
        // Without an item, Free Mode closes 10 seconds after the last key.
        stage.advance(by: .seconds(11))
        stage.press("D")
        stage.advance(by: .seconds(11))
        #expect(stage.frame?.content == .freeMode && stage.pointer.heldButtons == [.primary])
    }

    /// What the person does with the keys of Free Mode during the pickup, and how far the item moves in 10 ms after it.
    /// Without a speed key, that is 6 points.
    struct KeysDuringThePickup: CustomTestStringConvertible {
        let testDescription: String
        var before = ["D"]
        let during: KeyEvent
        let distance: Double

        static let all = [
            KeysDuringThePickup(testDescription: "D comes up", during: .up("D"), distance: 0),
            KeysDuringThePickup(testDescription: "A goes down, too", during: .down("A"), distance: 0),
            KeysDuringThePickup(testDescription: "A comes up", before: ["A", "D"], during: .up("A"), distance: 6),
            KeysDuringThePickup(testDescription: "; goes down", during: .down("Semicolon"), distance: 48),
            KeysDuringThePickup(
                testDescription: "; comes up", before: ["Semicolon", "D"], during: .up("Semicolon"), distance: 6),
        ]
    }

    @Test("Keys that change during the pickup count as soon as the item is back at its place",
          arguments: KeysDuringThePickup.all, [0, 1, 4, 5])
    func keysDuringThePickup(keys: KeysDuringThePickup, step: Int) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in keys.before { stage.press(key) }
        // During the move to the item, the press, the last small move or the way back.
        stage.pointer.once(.posted, ofEvent: step) { #expect(stage.meanwhile(keys.during) == .consume) }
        stage.tap("U")
        #expect(stage.pointer.location == DesktopPoint(x: 108, y: 100))
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.location == DesktopPoint(x: 100, y: 100))
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 100 + keys.distance, y: 100))
    }

    // MARK: Scroll keys

    @Test("While an item is held, the scroll keys do nothing", arguments: [DragKind.toggleInFreeMode, .holdInFreeMode])
    func scrollKeys(kind: DragKind) {
        let stage = kind.begin()
        let events = stage.pointer.events
        #expect(stage.press("Slash") == .consume)
        stage.advance(by: .milliseconds(100))
        #expect(stage.release("Slash") == .consume)
        #expect(stage.pointer.events == events && stage.frame?.dragPhase == "Holding the item")
    }

    /// Otherwise they would scroll away what is picked up.
    @Test("Lines that have not come yet when the drag key goes down do not come any more")
    func owedLines() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.holdFrames()
        stage.tap("M", "Comma", "U")
        stage.showFrames()
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.lineScrolls.isEmpty && stage.pointer.heldButtons == [.primary])
        #expect(stage.frame?.dragPhase == "Holding the item")
    }

    @Test("If two opposite scroll keys are down, the release of one during the drag scrolls and drops nothing",
          arguments: [DragKind.toggleInFreeMode, .holdInFreeMode], [true, false])
    func oppositeScrollKeys(kind: DragKind, duringThePickup: Bool) {
        let stage = RuntimeStage(kind.settings)
        stage.openFreeMode()
        stage.press("Slash")
        stage.press("Period")
        let scrolls = stage.pointer.lineScrolls
        if duringThePickup {
            stage.pointer.once(.posted, of: { $0.primitive.isPress }) { stage.meanwhile(.up("Period")) }
        }
        stage.press("U")
        if kind == .toggleInFreeMode { stage.release("U") }
        if !duringThePickup { stage.release("Period") }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.lineScrolls == scrolls && stage.pointer.pixelScrolls.isEmpty)
        #expect(stage.pointer.heldButtons == [.primary] && stage.frame?.dragPhase == "Holding the item")
    }
}
