import Testing
@testable import ArpinoCore

/// The drag key: choose an item, pick it up, choose where it goes, drop it. With Toggle, each step is a tap of the key.
/// With Hold, the key stays down from the pickup to the drop. Nobody has to wait between two keys, see also
/// `FastTypingTests`.
@Suite("Drags with the drag key")
struct DragKeyTests {
    /// The spot of A, Y and H on the display of 1440 by 900 points. In the grid, the item is there.
    private let item = DesktopPoint(x: 1384, y: 21)
    /// Where the item is after the three small moves of its pickup.
    private let pickedUp = DesktopPoint(x: 1376, y: 21)
    /// The spot of A, S and D.
    private let destination = DesktopPoint(x: 146, y: 7)

    // MARK: From the first tap to the drop

    @Test("With Toggle, a tap picks the item up, it can go to several destinations, and a tap drops it",
          arguments: ["U", "F8"])
    func toggle(key: String) throws {
        let stage = RuntimeStage(try .testing(["drag.key": .string(key), "drag.gesture": "toggle"]))
        stage.openGrid()
        stage.tap(key)
        #expect(stage.frame?.dragPhase == "Drag")
        stage.tap("A", "Y", "H")
        #expect(stage.frame?.dragPhase == "Item selected" && stage.pointer.events.isEmpty)
        stage.tap(key)
        #expect(stage.frame?.dragPhase == "Holding the item")
        stage.tap("A", "S", "D")
        #expect(stage.pointer.location == DesktopPoint(x: 146, y: 7))
        stage.tap("E", "A", "A")
        #expect(stage.pointer.location == DesktopPoint(x: 11, y: 682))
        #expect(stage.pointer.heldButtons == [.primary])
        stage.tap(key)
        #expect(stage.pointer.primitives.filter { $0.isPress || $0.isRelease } == .click())
        stage.expectAtRest()
    }

    @Test("With Hold, the item is held as long as the key is down")
    func hold() {
        let stage = stageWithChosenItem(.hold)
        #expect(stage.frame?.dragPhase == "Item selected" && stage.pointer.events.isEmpty)
        stage.press("U")
        #expect(stage.frame?.dragPhase == "Holding the item")
        stage.tap("A", "S", "D")
        #expect(stage.pointer.location == DesktopPoint(x: 146, y: 7))
        #expect(stage.pointer.heldButtons == [.primary])
        stage.release("U")
        #expect(stage.pointer.primitives.filter { $0.isPress || $0.isRelease } == .click())
        stage.expectAtRest()
    }

    @Test("While the drag key is down, the overlay says what its release does, also without on-screen hints")
    func words() {
        func words(_ stage: RuntimeStage) -> String? { stage.frame?.dragStatus?.statusText(showingHints: false) }
        let stage = stageWithChosenItem()
        #expect(words(stage) == "Item selected")
        stage.press("U")
        #expect(words(stage) == "Item selected · Release U to pick it up")
        stage.release("U")
        #expect(words(stage) == "Holding the item · Escape releases it here")
        let drop = "Holding the item · Release U to drop it here · Escape releases it here"
        stage.press("U")
        #expect(words(stage) == drop && words(DragKind.hold.begin()) == drop)
    }

    @Test("Once a row or a square is chosen, the item drops at the mark and not where it is",
          arguments: [["A"], ["A", "Y"]])
    func wordsForTheMark(choice: [String]) {
        let stage = DragKind.toggle.begin()
        func words() -> String? { stage.frame?.dragStatus?.statusText() }
        choice.forEach { stage.tap($0) }
        let mark = stage.frame?.markedPoint
        #expect(words()?.contains(" · Tap U to drop it at the mark · ") == true)
        stage.press("U")
        #expect(words()?.contains(" · Release U to drop it at the mark · ") == true)
        stage.release("U")
        #expect(stage.pointer.location == mark)
        stage.expectAtRest()
    }

    // MARK: Choosing the item

    @Test("The item is where a click key would click now, whether the drag key or the choice comes first", arguments: [
        (["A"], DesktopPoint(x: 720, y: 28)), (["A", "Y"], DesktopPoint(x: 1395, y: 28)),
        (["A", "Y", "ArrowLeft"], DesktopPoint(x: 1394, y: 28)), (["ArrowDown"], DesktopPoint(x: 720, y: 451)),
    ] as [([String], DesktopPoint)], [DragKind.toggle, .hold])
    func chosenPlace(_ choice: (keys: [String], place: DesktopPoint), kind: DragKind) {
        for beginsWithTheDragKey in [true, false] {
            let stage = RuntimeStage(kind.settings)
            stage.openGrid()
            if beginsWithTheDragKey { stage.tap("U") }
            for key in choice.keys { stage.tap(key) }
            stage.press("U")
            if kind == .toggle {
                #expect(stage.frame?.dragPhase == "Item selected" && stage.pointer.events.isEmpty)
                #expect(stage.frame?.markedPoint == choice.place)
                stage.release("U")
            }
            #expect(stage.frame?.dragPhase == "Holding the item" && stage.pointer.moves.first == choice.place)
            stage.tap("A", "S", "D")
            #expect(stage.pointer.location == destination && stage.pointer.heldButtons == [.primary])
        }
    }

    @Test("In Continuous Grid too, the drag key takes the chosen place, and after the drop everything closes")
    func continuousGrid() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A", "U")
        #expect(stage.frame?.isContinuous == false && stage.pointer.moves.first == DesktopPoint(x: 720, y: 28))
        stage.tap("U")
        stage.expectAtRest()
    }

    @Test("Delete takes back the choice of the item")
    func undo() {
        let stage = stageWithChosenItem()
        stage.tap("Delete")
        #expect(stage.frame?.dragPhase == "Drag" && stage.frame?.stage == .cellSelected)
        stage.tap("S", "U")
        #expect(stage.pointer.moves.first == DesktopPoint(x: 1384, y: 7))
    }

    @Test("Once the item is chosen, a letter changes nothing", arguments: ["H", "J"])
    func letterAfterTheChoice(key: String) {
        let stage = stageWithChosenItem()
        let frame = stage.frame
        stage.tap(key)
        #expect(stage.frame == frame)
        stage.tap("U")
        #expect(stage.pointer.moves.first == item)
    }

    @Test("If two letters overlap, the last one chooses the item when it comes up")
    func overlappingLetters() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("U", "A")
        stage.press("Y")
        stage.press("H")
        stage.release("Y")
        #expect(stage.frame?.dragPhase == "Drag")
        stage.release("H")
        #expect(stage.frame?.dragPhase == "Item selected")
    }

    @Test("If the last letter is still down when the drag key comes, it has chosen the item already")
    func lastLetterIsDownAtThePickup() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("U", "A", "Y")
        stage.press("H")
        #expect(stage.frame?.dragPhase == "Drag")
        stage.press("U")
        #expect(stage.frame?.dragPhase == "Item selected")
        stage.release("H")
        stage.release("U")
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.pointer.moves.first == item)
    }

    @Test("While a click waits for the overlay, the drag key does nothing, because the click was meant")
    func clickWaits() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.holdFrames()
        stage.tap("H", "U")
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: item))
        stage.expectAtRest()
    }

    @Test("If Guided marks a control, the item is there. While it still searches, the item is at the exact spot",
          arguments: [true, false])
    func guided(suggests: Bool) throws {
        let stage = RuntimeStage(isGuided: true), control = DesktopPoint(x: 1390, y: 24)
        stage.openGrid()
        stage.tap("A", "Y", "H")
        let search = try #require(stage.guided.searches.last)
        if suggests { search.find(DesktopRect(x: 1380, y: 14, width: 20, height: 20), at: control) }
        stage.tap("U")
        if suggests {
            try stage.confirmSuggestion()
        } else {
            search.find(DesktopRect(x: 1380, y: 14, width: 20, height: 20), at: control)
            stage.settle()
        }
        #expect(stage.pointer.moves.first == (suggests ? control : item))
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.frame?.guidance == nil)
    }

    @Test("While the last letter is down, the drag key takes its click back and picks up at its spot")
    func lastLetterIsDown() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.tap("U")
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.pointer.moves.first == item)
        let events = stage.pointer.events
        stage.release("H")
        #expect(stage.pointer.events == events)
    }

    @Test("While another key is about to click, the drag key does nothing", arguments: ["Space", "Z", "Return"])
    func anotherKeyIsDown(key: String) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A")
        stage.press(key)
        let frame = stage.frame
        #expect(stage.press("U") == .consume)
        stage.release("U")
        #expect(stage.frame == frame)
        stage.release(key)
        #expect(stage.pointer.primitives == .click(count: key == "Z" ? 2 : 1, at: DesktopPoint(x: 720, y: 28)))
    }

    @Test("While clicks are off, the drag key does nothing", arguments: [true, false])
    func clicksOff(inFreeMode: Bool) {
        let stage = RuntimeStage(clicksAreOn: false)
        if inFreeMode { stage.openFreeMode() } else { stage.openGrid() }
        let frame = stage.frame
        #expect(stage.press("U") == .consume)
        #expect(stage.release("U") == .consume)
        #expect(stage.frame == frame && stage.pointer.requests.isEmpty)
    }

    /// Only a drag goes on, because its item can go to another app.
    @Test("While the drag key is down but drags nothing, Command-Tab closes the mode", arguments: [true, false])
    func goingElsewhere(inFreeMode: Bool) {
        let stage = RuntimeStage(clicksAreOn: false)
        if inFreeMode { stage.openFreeMode() } else { stage.openGrid() }
        stage.press("U")
        #expect(stage.press("Tab", [.command]) == .passThrough && stage.frame == nil)
        #expect(stage.release("Tab", [.command]) == .passThrough && stage.release("U") == .consume)
        stage.expectAtRest()
    }

    @Test("After the drag key, Command-Tab closes the grid as long as no item is picked up",
          arguments: [["U"], ["U", "A"], ["U", "A", "Y", "H"]])
    func goingElsewhereWhileChoosing(keys: [String]) {
        let stage = RuntimeStage()
        stage.openGrid()
        for key in keys { stage.tap(key) }
        #expect(stage.frame?.dragPhase != nil)
        #expect(stage.press("Tab", [.command]) == .passThrough && stage.release("Tab") == .passThrough)
        stage.expectAtRest()
        #expect(stage.pointer.events.isEmpty)
    }

    // MARK: Choosing the item in Free Mode

    @Test("In Free Mode, the item is what was under the pointer when the key went down")
    func freeMode() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("U")
        // Before the key comes up, the mouse moves the pointer.
        stage.pointer.location = DesktopPoint(x: 400, y: 300)
        stage.release("U")
        #expect(stage.pointer.moves.first == DesktopPoint(x: 100, y: 100))
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.frame?.content == .freeMode)
        stage.tap("U")
        stage.expectAtRest()
    }

    @Test("From the press of the drag key to the end of the pickup, the movement keys move nothing")
    func movementKeyIsDown() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.press("U")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100)])
        stage.release("U")
        stage.advance(by: .milliseconds(50))
        #expect(stage.pointer.location == DesktopPoint(x: 106, y: 100) && stage.pointer.heldButtons == [.primary])
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location == DesktopPoint(x: 112, y: 100))
    }

    @Test("If a movement or speed key comes up while the drag key is down, the pickup still begins",
          arguments: ["D", "J"])
    func otherKeyComesUp(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press(key)
        stage.press("U")
        stage.release(key)
        // Arpino reads the held keys every 50 ms.
        stage.advance(by: .milliseconds(50))
        stage.release("U")
        #expect(stage.frame?.dragPhase == "Holding the item")
    }

    @Test("If the pointer is on another display or nowhere, the drag key closes Free Mode", arguments: [
        DesktopPoint(x: 1_500, y: 100), nil,
    ])
    func pointerIsElsewhere(pointer: DesktopPoint?) {
        let stage = RuntimeStage(displays: .twoDisplays)
        stage.openFreeMode()
        stage.pointer.location = pointer
        stage.tap("U")
        #expect(stage.pointer.requests.isEmpty)
        #expect(stage.status == (pointer == nil ? .ready : .modeClosed(.pointerOnOtherDisplay)))
        stage.expectAtRest()
    }

    // MARK: The pickup

    @Test("If the drag key is faster than the overlay, the pickup begins as soon as the item is on screen",
          arguments: [DragKind.toggle, .hold])
    func pressBeforeTheFrame(kind: DragKind) {
        let stage = RuntimeStage(kind.settings)
        stage.openGrid()
        stage.tap("U", "A", "Y")
        stage.holdFrames()
        stage.tap("H")
        stage.press("U")
        if kind == .toggle { stage.release("U") }
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.pointer.location == pickedUp)
    }

    @Test("The button goes down on the item, also if the hand moves the mouse just then")
    func mouseMovesAway() {
        let stage = stageWithChosenItem()
        stage.pointer.once(.preparing, of: { $0.primitive.isPress }) {
            stage.pointer.location = DesktopPoint(x: 300, y: 200)
        }
        stage.tap("U")
        #expect(stage.pointer.primitives.first == .move(to: item) && stage.pointer.pressPlaces == [item])
        #expect(stage.pointer.location == pickedUp && stage.pointer.heldButtons == [.primary])
    }

    @Test("The button goes down only when the overlay says that the item is being picked up")
    func pressWaitsForTheFrame() {
        let stage = stageWithChosenItem()
        stage.pointer.once(.posted) { stage.holdFrames() }
        stage.tap("U")
        #expect(stage.pointer.primitives == [.move(to: item)])
        stage.showFrames()
        #expect(stage.pointer.location == pickedUp && stage.pointer.heldButtons == [.primary])
    }

    @Test("The small moves of the pickup do not wait for the overlay")
    func pickupBeforeTheFrame() {
        let stage = stageWithChosenItem()
        stage.pointer.once(.posted, of: { $0.primitive.isPress }) { stage.holdFrames() }
        stage.tap("U")
        #expect(stage.pointer.location == pickedUp)
        // The overlay was asked to say that the item is held, and it has not answered yet.
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.screen.heldAnswers.count == 1)
    }

    @Test("Another tap of the drag key drops the item, also if the pickup is not over yet", arguments: 0..<5)
    func tapDuringThePickup(step: Int) {
        let stage = stageWithChosenItem()
        // The move to the item, the press and three small moves. The way back and the release follow at once.
        stage.pointer.once(.preparing, ofEvent: step) { stage.runtime.tap("U") }
        stage.tap("U")
        #expect(stage.pointer.location == item && stage.pointer.heldButtons.isEmpty)
        #expect(stage.pointer.events.count == 7)
        stage.expectAtRest()
    }

    @Test("Letters that come during the pickup already choose the destination", arguments: 0..<5)
    func lettersDuringThePickup(step: Int) {
        let stage = stageWithChosenItem()
        stage.pointer.once(.preparing, ofEvent: step) { stage.runtime.tap("A", "S", "D") }
        stage.tap("U")
        #expect(stage.pointer.location == destination && stage.pointer.heldButtons == [.primary])
        #expect(stage.frame?.dragPhase == "Holding the item")
    }

    @Test("A letter and the drag key during the pickup already say where the item drops", arguments: 0..<5)
    func dropDuringThePickup(step: Int) {
        let stage = stageWithChosenItem()
        stage.pointer.once(.preparing, ofEvent: step) { stage.runtime.tap("S", "U") }
        stage.tap("U")
        #expect(stage.pointer.location == DesktopPoint(x: 720, y: 84) && stage.pointer.heldButtons.isEmpty)
        stage.expectAtRest()
    }

    @Test("With Hold, the pickup ends as soon as the key comes up, unless the person has already chosen a destination",
          arguments: 0..<5, [[], ["S", "Delete"]])
    func holdEndsDuringThePickup(step: Int, keys: [String]) {
        let stage = stageWithChosenItem(.hold)
        stage.pointer.once(.preparing, ofEvent: step) {
            for key in keys { stage.runtime.tap(key) }
            #expect(stage.meanwhile(.up("U")) == .consume)
        }
        stage.press("U")
        // The steps before that one, and a release if the button was down.
        #expect(stage.pointer.events.count == step + (step > 1 ? 1 : 0))
        stage.expectAtRest()
    }

    // MARK: The drop

    @Test("The item drops in the middle of what is chosen, or where it is if nothing is",
          arguments: [DragKind.toggle, .hold], [
        ([], DesktopPoint(x: 1384, y: 21)),
        (["S"], DesktopPoint(x: 720, y: 84)),
        (["S", "D"], DesktopPoint(x: 225, y: 84)),
        (["S", "D", "Delete"], DesktopPoint(x: 720, y: 84)),
        (["S", "Delete"], DesktopPoint(x: 1384, y: 21)),
    ] as [([String], DesktopPoint)])
    func drop(kind: DragKind, expected: (keys: [String], point: DesktopPoint)) {
        let stage = kind.begin()
        for key in expected.keys { stage.tap(key) }
        #expect(stage.pointer.location == item)
        if kind == .toggle { stage.press("U") }
        stage.release("U")
        #expect(stage.pointer.location == expected.point && stage.pointer.primitives.last == .buttonUp(.primary))
        stage.expectAtRest()
    }

    @Test("Free Mode takes over where the item is, so a row that was chosen before no longer counts",
          arguments: [DragKind.toggle, .hold])
    func dropInFreeMode(kind: DragKind) {
        let stage = kind.begin()
        stage.tap("S", "M")
        if kind == .toggle { stage.press("U") }
        stage.release("U")
        #expect(stage.pointer.location == item && stage.pointer.primitives.last == .buttonUp(.primary))
        stage.expectAtRest()
    }

    @Test("If the last letter is still down, the item goes to its spot before it drops",
          arguments: [DragKind.toggle, .hold])
    func lastLetterIsDownAtTheDrop(kind: DragKind) {
        let stage = kind.begin()
        stage.tap("A", "S")
        stage.press("D")
        #expect(stage.pointer.location == item)
        if kind == .toggle { stage.press("U") }
        stage.release("U")
        #expect(stage.pointer.location == destination && stage.pointer.primitives.last == .buttonUp(.primary))
        stage.release("D")
        stage.expectAtRest()
    }

    @Test("A drop that comes before the overlay shows the chosen row still goes to its middle")
    func dropBeforeTheFrame() {
        let stage = DragKind.toggle.begin()
        let events = stage.pointer.events
        stage.holdFrames()
        stage.tap("S", "U")
        #expect(stage.pointer.events == events)
        stage.showFrames()
        #expect(stage.pointer.location == DesktopPoint(x: 720, y: 84) && stage.pointer.heldButtons.isEmpty)
        stage.expectAtRest()
    }

    @Test("Once the item is on its way to be dropped, no key changes that", arguments: [0, 1])
    func keysDuringTheDrop(step: Int) {
        let stage = DragKind.toggle.begin()
        stage.tap("S")
        // The way to the middle of the row has two moves.
        stage.pointer.once(.posted, ofEvent: step) {
            #expect(stage.frame?.dragPhase == "Dropping the item" && stage.pointer.heldButtons == [.primary])
            stage.runtime.tap("U", "L", "Delete", "M", "Space")
        }
        stage.tap("U")
        #expect(stage.pointer.location == DesktopPoint(x: 720, y: 84))
        #expect(stage.pointer.primitives.filter(\.isRelease) == [.buttonUp(.primary)])
        stage.expectAtRest()
    }

    @Test("With Hold, an item that is on its way still arrives, even if the key comes up before that",
          arguments: [0, 1])
    func holdEndsOnTheWay(step: Int) {
        let stage = DragKind.hold.begin()
        stage.pointer.once(.posted, ofEvent: step) { stage.meanwhile(.up("U")) }
        stage.tap("A", "S", "D")
        #expect(stage.pointer.location == destination)
        #expect(stage.pointer.primitives.last == .buttonUp(.primary))
        stage.expectAtRest()
    }

    @Test("If the overlay is late on the way, the item waits for it. If it fails, the item drops at once",
          arguments: [true, false])
    func holdEndsBeforeTheNextFrame(frameAppears: Bool) {
        let stage = DragKind.hold.begin()
        stage.pointer.once(.posted) { stage.holdFrames() }
        stage.tap("A", "S", "D")
        stage.release("U")
        // The first of the two moves to the destination ends there.
        let onTheWay = DragPath.arrival(at: destination, from: item).first
        #expect(stage.pointer.location == onTheWay && stage.pointer.heldButtons == [.primary])
        stage.screen.answerAtOnce()
        stage.screen.answerAll(visible: frameAppears)
        stage.settle()
        #expect(stage.pointer.location == (frameAppears ? destination : onTheWay))
        #expect(stage.pointer.heldButtons.isEmpty && stage.frame == nil)
        #expect(stage.phase == (frameAppears ? .ready : .unavailable))
    }

    // MARK: The arrow keys

    @Test("Before the pickup, the arrow keys move the spot of the item, and Delete takes that back as one step")
    func nudgeOfTheSpot() {
        let stage = stageWithChosenItem()
        stage.tap("ArrowRight", "ArrowDown")
        #expect(stage.frame?.dragPhase == "Item selected")
        #expect(stage.frame?.markedPoint == DesktopPoint(x: 1385, y: 22))
        stage.tap("Delete")
        #expect(stage.frame?.markedPoint == item)
        stage.tap("ArrowLeft", "U")
        #expect(stage.pointer.moves.first == DesktopPoint(x: 1383, y: 21))
    }

    @Test("After it, they move the item from its place, from its destination or from the middle of a row", arguments: [
        ([], DesktopPoint(x: 1384, y: 21)), (["A", "S", "D"], DesktopPoint(x: 146, y: 7)),
        (["S"], DesktopPoint(x: 720, y: 84)),
    ] as [([String], DesktopPoint)])
    func nudgeOfTheItem(keys: [String], start: DesktopPoint) {
        let stage = DragKind.toggle.begin()
        for key in keys { stage.tap(key) }
        stage.tap("ArrowLeft", "ArrowLeft", "ArrowDown")
        let end = DesktopPoint(x: start.x - 2, y: start.y + 1)
        #expect(stage.pointer.location == end && stage.pointer.heldButtons == [.primary])
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.frame?.stage == .fullGrid)
        stage.tap("U")
        #expect(stage.pointer.location == end)
        stage.expectAtRest()
    }

    @Test("However fast the steps come, the item goes to the last one at once", arguments: FakePointer.Moment.allCases)
    func heldArrowKey(moment: FakePointer.Moment) {
        let stage = DragKind.toggle.begin(), events = stage.pointer.events.count
        stage.pointer.once(moment) {
            for _ in 0..<20 { stage.meanwhile(.repeated("ArrowRight")) }
        }
        stage.press("ArrowRight")
        #expect(stage.pointer.location == DesktopPoint(x: 1405, y: 21))
        #expect(stage.pointer.events.count == events + 3, "one move for the first step, and two for all others")
    }

    @Test("If the last letter is still down, the item goes to its spot and the step at once")
    func nudgeWithALetter() {
        let stage = DragKind.toggle.begin()
        stage.tap("A", "S")
        stage.press("D")
        stage.tap("ArrowUp")
        stage.release("D")
        #expect(stage.pointer.location == DesktopPoint(x: 146, y: 6))
        #expect(!stage.pointer.moves.contains(destination))
    }

    // MARK: Other keys

    @Test("While an item is held, the keys that click do nothing", arguments: DragKind.withDragKey)
    func clickKeys(kind: DragKind) {
        let stage = kind.begin()
        let events = stage.pointer.events
        for key in ["Space", "Z", "X", "Return", "PageUp", "PageDown", "V", "B", "R", "Tab"] {
            #expect(stage.press(key) == .consume)
            #expect(stage.release(key) == .consume)
        }
        #expect(stage.pointer.events == events && stage.frame?.dragPhase == "Holding the item")
    }

    @Test("Once the drag key is down for the drop, the keys of the grid do nothing")
    func keysDuringTheLastTap() {
        let stage = DragKind.toggle.begin()
        stage.tap("S")
        stage.press("U")
        let frame = stage.frame
        #expect(frame?.dragPhase == "Holding the item")
        for key in ["D", "Delete", "M"] {
            #expect(stage.press(key) == .consume)
            #expect(stage.release(key) == .consume)
        }
        #expect(stage.frame == frame)
        stage.release("U")
        #expect(stage.pointer.location == DesktopPoint(x: 720, y: 84))
    }

    @Test("Before that, the next key counts although the drag key is still down")
    func keysDuringTheOtherTaps() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.press("U")
        stage.tap("A")
        #expect(stage.frame?.stage == .rowSelected)
        stage.release("U")
        stage.tap("Y", "H")
        stage.press("U")
        // The way of the item begins when the drag key comes up. The keys can come before that.
        stage.tap("A", "S", "D", "M")
        #expect(stage.pointer.events.isEmpty && stage.frame?.content == .freeMode)
        stage.release("U")
        #expect(stage.pointer.moves.first == item && stage.pointer.location == destination)
        #expect(stage.frame?.content == .freeMode && stage.frame?.dragPhase == "Holding the item")
    }

    @Test("The repeats that macOS sends for a drag key that stays down do nothing", arguments: [
        DragKind.toggle, .hold,
    ])
    func repeats(kind: DragKind) {
        let stage = stageWithChosenItem(kind)
        stage.press("U")
        let events = stage.pointer.events
        #expect(stage.send(.repeated("U")) == .consume)
        #expect(stage.pointer.events == events && events.isEmpty == (kind == .toggle))
    }

    // MARK: Helpers

    /// The person has chosen the item, and nothing is picked up yet.
    private func stageWithChosenItem(_ kind: DragKind = .toggle) -> RuntimeStage {
        let stage = RuntimeStage(kind.settings)
        stage.openGrid()
        stage.tap("U", "A", "Y", "H")
        return stage
    }
}
