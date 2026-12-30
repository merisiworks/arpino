import Testing
@testable import ArpinoCore

/// Nobody looks at Arpino while they type. A key means the place where the pointer is at that moment, or where the keys
/// before it send the pointer. The key can have to wait, and the hand can move the mouse meanwhile. Neither changes
/// what the person has meant.
@Suite("Where a key acts")
struct KeyPlaceTests {
    /// Where the hand takes the mouse.
    private static let elsewhere = DesktopPoint(x: 900, y: 450)
    /// The hand goes on after the last key. No key means this place.
    private static let later = DesktopPoint(x: 300, y: 300)

    /// The keys that press a button in Free Mode.
    static let pressingKeys = ["Space", "Return", "U"]

    /// Keys that move the pointer, and where it is then. It begins at (100, 100).
    struct Way: Sendable, CustomTestStringConvertible {
        let keys: [String], end: DesktopPoint, beginsInTheGrid: Bool
        var testDescription: String { keys.joined(separator: " ") }

        init(_ keys: String, to end: DesktopPoint, beginsInTheGrid: Bool = false) {
            (self.keys, self.end) = (keys.split(separator: " ").map(String.init), end)
            self.beginsInTheGrid = beginsInTheGrid
        }

        static let all = [
            Way("ArrowRight", to: .init(x: 101, y: 100)),
            Way("ArrowRight ArrowRight ArrowDown", to: .init(x: 102, y: 101)),
            // The middle of the first row, and the middle of a cell.
            Way("A M", to: .init(x: 720, y: 28), beginsInTheGrid: true),
            Way("A Y M", to: .init(x: 1_395, y: 28), beginsInTheGrid: true),
            Way("A Y M ArrowLeft", to: .init(x: 1_394, y: 28), beginsInTheGrid: true),
        ]

        func begin() -> RuntimeStage {
            let stage = RuntimeStage(.steady)
            if beginsInTheGrid { stage.openGrid() } else { stage.openFreeMode() }
            return stage
        }

        func isTheLastMove(_ event: FakePointer.Event) -> Bool { event.primitive == .move(to: end) }
    }

    @Test("A key that waits for a move of Arpino acts at the end of that move, wherever the hand takes the mouse",
          arguments: Way.all, pressingKeys)
    func beforeTheMove(way: Way, key: String) {
        let stage = way.begin(), firstMove = PausePoint()
        stage.pointer.once(.preparing) { firstMove.stop() }
        for key in way.keys + [key] {
            stage.meanwhile(.down(key))
            stage.meanwhile(.up(key))
        }
        #expect(firstMove.waitUntilReached())
        stage.pointer.location = Self.elsewhere
        stage.pointer.once(.submitted, of: way.isTheLastMove) { stage.pointer.location = Self.later }
        firstMove.resume()
        stage.settle()
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.pressPlaces == [way.end])
    }

    /// The person sees the pointer there. Only Arpino still waits until macOS confirms the move, and on a busy Mac that
    /// can take a while.
    @Test("If macOS has made that move already, the key acts where the pointer is by then",
          arguments: Way.all, pressingKeys)
    func afterTheMove(way: Way, key: String) {
        let stage = way.begin()
        stage.pointer.once(.submitted, of: way.isTheLastMove) {
            stage.pointer.location = Self.elsewhere
            stage.typeMeanwhile(key)
            stage.pointer.location = Self.later
        }
        for key in way.keys { stage.tap(key) }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.pressPlaces == [Self.elsewhere])
    }

    /// macOS needs a moment for that, and on a busy Mac a longer one.
    @Test("As long as macOS still names the place where that move began, the key acts at the end of the move",
          arguments: Way.all, pressingKeys)
    func beforeMacOSNamesTheNewPlace(way: Way, key: String) {
        let stage = way.begin(), start = Locked<DesktopPoint?>(nil)
        stage.pointer.once(.checked, of: way.isTheLastMove) { start.value = stage.pointer.location }
        stage.pointer.once(.submitted, of: way.isTheLastMove) {
            stage.pointer.location = start.value
            stage.typeMeanwhile(key)
            stage.pointer.location = way.end
        }
        for key in way.keys { stage.tap(key) }
        stage.advance(by: .milliseconds(100))
        #expect(start.value != nil && start.value != way.end)
        #expect(stage.pointer.pressPlaces == [way.end])
    }

    @Test("An arrow key begins its step there too")
    func arrowKeyAfterTheMove() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.pointer.once(.submitted) {
            stage.pointer.location = Self.elsewhere
            stage.typeMeanwhile("ArrowRight", "ArrowRight", "Space")
            stage.pointer.location = Self.later
        }
        stage.tap("ArrowRight")
        #expect(stage.pointer.moves.first == DesktopPoint(x: 101, y: 100))
        #expect(stage.pointer.pressPlaces == [DesktopPoint(x: Self.elsewhere.x + 2, y: Self.elsewhere.y)])
    }

    /// What Arpino is busy with when the key comes. None of it moves the pointer.
    enum Business: CaseIterable {
        /// The button of the click before comes up.
        case release
        /// The app gets the last lines of a scroll key that is up again.
        case scroll
    }

    @Test("While Arpino does something that does not move the pointer, a key acts where the pointer is at the key",
          arguments: Business.allCases, pressingKeys)
    func duringSomethingElse(business: Business, key: String) {
        let stage = RuntimeStage(.steady), place = DesktopPoint(x: 100, y: 100)
        stage.openFreeMode()
        let busyKey = business == .release ? "Space" : "Comma"
        stage.pointer.once(.submitted, of: { business == .release ? $0.primitive.isRelease : !$0.primitive.isPress }) {
            if business == .scroll { stage.meanwhile(.up(busyKey)) }
            stage.typeMeanwhile(key)
            stage.pointer.location = Self.later
        }
        stage.press(busyKey)
        if business == .release { stage.release(busyKey) }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.pressPlaces == (business == .release ? [place, place] : [place]))
    }

    /// The runtime asks macOS without its lock. So a move can be made and end between that and the key's turn.
    @Test("If a move of Arpino ends while macOS is asked where the pointer is, the key acts at the end of that move",
          arguments: ["Space", "Return"])
    func duringTheQuestion(key: String) {
        let stage = RuntimeStage(.steady), move = PausePoint(), end = DesktopPoint(x: 101, y: 100)
        stage.openFreeMode()
        stage.pointer.once(.preparing, of: \.primitive.isMove) { move.stop() }
        stage.meanwhile(.down("ArrowRight"))
        #expect(move.waitUntilReached())
        stage.beforePointerRead.once(atPass: key == "Return" ? 2 : 1) {
            stage.pointer.once(.submitted, of: \.primitive.isMove) { stage.pointer.location = Self.elsewhere }
            move.resume()
            stage.settle()
        }
        stage.typeMeanwhile(key)
        stage.settle()
        #expect(stage.pointer.moves == [end] && stage.pointer.pressPlaces == [end])
    }

    /// Those keys move the pointer until they come up, so nobody can mean the end of that.
    @Test("While a movement key is held, a click goes where the pointer was at its key", arguments: ["Space", "Return"])
    func heldMovementKey(key: String) {
        let stage = RuntimeStage(.steady), place = Locked<DesktopPoint?>(nil)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(30))
        // One step more is on its way already.
        stage.pointer.once(.checked, of: \.primitive.isMove) {
            stage.typeMeanwhile(key)
            place.value = stage.pointer.location
        }
        stage.advance(by: .milliseconds(10))
        #expect(place.value == DesktopPoint(x: 118, y: 100) && stage.pointer.moves.count == 4)
        #expect(stage.pointer.pressPlaces == [place.value])
    }

    /// When Return comes up, seen from the move of an arrow key that was tapped meanwhile.
    enum ReleaseOfReturn: CaseIterable { case beforeTheMove, afterTheMove, afterItsEnd }

    @Test("Return clicks where the pointer is when the key comes up, or at the end of a move that comes before",
          arguments: ReleaseOfReturn.allCases)
    func releaseOfReturn(moment: ReleaseOfReturn) {
        let stage = RuntimeStage(.steady), end = DesktopPoint(x: 101, y: 100)
        stage.openFreeMode()
        stage.press("Return")
        if moment != .afterItsEnd {
            stage.pointer.once(moment == .beforeTheMove ? .preparing : .submitted, of: \.primitive.isMove) {
                stage.pointer.location = Self.elsewhere
                stage.meanwhile(.up("Return"))
                if moment == .afterTheMove { stage.pointer.location = Self.later }
            }
        }
        if moment == .beforeTheMove {
            stage.pointer.once(.submitted, of: \.primitive.isMove) { stage.pointer.location = Self.later }
        }
        stage.tap("ArrowRight")
        if moment == .afterItsEnd {
            #expect(stage.pointer.location == end && stage.pointer.pressPlaces.isEmpty)
            stage.pointer.location = Self.elsewhere
            stage.release("Return")
        }
        #expect(stage.pointer.moves == [end])
        #expect(stage.pointer.pressPlaces == [moment == .beforeTheMove ? end : Self.elsewhere])
        stage.expectAtRest()
    }

    /// Such a step begins where the movement keys have brought the pointer by then.
    @Test("Return also waits for the step of an arrow key that came while a movement key moved the pointer")
    func returnBehindAnOwedStep() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in ["Return", "D"] { stage.press(key) }
        stage.advance(by: .milliseconds(20))
        stage.pointer.once(.preparing, of: \.primitive.isMove) {
            stage.typeMeanwhile("ArrowRight")
            stage.meanwhile(.up("Return"))
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.pressPlaces == [DesktopPoint(x: 119, y: 100)])
        stage.expectAtRest()
    }

    @Test("A button that goes down again while its item still moves goes down where the item drops")
    func pressBehindADrop() {
        let stage = RuntimeStage(.steady), start = DesktopPoint(x: 100, y: 100)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.preparing, of: \.primitive.isMove) {
            stage.meanwhile(.up("Space"))
            stage.typeMeanwhile("Space")
        }
        stage.tap("ArrowRight")
        #expect(stage.pointer.pressPlaces == [start, DesktopPoint(x: 101, y: 100)])
        #expect(stage.pointer.heldButtons.isEmpty)
    }

    @Test("The shortcut of Free Mode opens it where the pointer was at that key, also if the mode has to wait",
          arguments: [elsewhere, nil])
    func shortcut(place: DesktopPoint?) {
        let stage = RuntimeStage(.testing.withTaps(free: .oneControlTap))
        stage.openGrid()
        // In Continuous Grid, it waits for the click.
        stage.tap("B", "A", "Y")
        stage.pointer.once(.submitted, of: \.primitive.isRelease) {
            stage.pointer.location = place
            stage.runtime.handleTap(.oneControlTap)
            stage.pointer.location = Self.later
        }
        stage.tap("H")
        #expect(stage.frame?.content == .freeMode)
        // If macOS did not say where that was, it says so when the mode opens.
        #expect(stage.frame?.freeMode?.origin == stage.frame?.geometry.gridPoint(at: place ?? Self.later))
    }
}
