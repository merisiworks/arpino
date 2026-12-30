import Testing
@testable import ArpinoCore

/// The arrow keys move the spot where a click key would click now, in small steps.
@Suite("Nudging the spot")
struct GridNudgeTests {
    // MARK: The arrow keys

    @Test("Each arrow key moves the spot by one point its own way, or by ten with Shift, and goes on while it is held",
          arguments: [("ArrowUp", 0, -1), ("ArrowDown", 0, 1), ("ArrowLeft", -1, 0), ("ArrowRight", 1, 0)], [1.0, 10])
    func arrows(arrow: (key: String, x: Double, y: Double), length: Double) {
        let stage = grid(after: ""), modifiers: Set<KeyModifier> = length == 10 ? [.shift] : []
        for count in 1...3 {
            let event = count == 1 ? KeyEvent.down(arrow.key, modifiers) : .repeated(arrow.key, modifiers)
            #expect(stage.send(event) == .consume)
            #expect(stage.frame?.nudge?.way == [arrow.x, arrow.y].map { $0 * length * Double(count) })
        }
        stage.release(arrow.key)
        stage.tap("Space")
        let way = length * 3
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 720 + arrow.x * way, y: 450 + arrow.y * way)))
        stage.expectAtRest()
    }

    @Test("They move it at every stage, also with nothing chosen", arguments: [
        ("", DesktopPoint(x: 720, y: 450)), ("A", DesktopPoint(x: 720, y: 28)), ("AY", middleOfCell),
    ])
    func everyStage(letters: String, start: DesktopPoint) {
        let stage = grid(after: letters), before = stage.frame
        stage.tap("ArrowRight", "ArrowDown")
        let end = DesktopPoint(x: start.x + 1, y: start.y + 1)
        #expect(stage.frame?.markedPoint == end)
        // The letters that still count stay on screen.
        #expect(stage.frame?.content == before?.content && stage.frame?.layout == before?.layout)
        stage.tap("Return")
        #expect(stage.pointer.primitives == .click(at: end))
        stage.expectAtRest()
    }

    @Test("Without Guided, they also move it while the last letter is down, and the release clicks there")
    func duringTheLastLetter() {
        let stage = grid(after: "AY")
        stage.press("H")
        stage.tap("ArrowRight", "ArrowRight", "ArrowUp")
        #expect(stage.frame?.content == .nudge && stage.pointer.requests.isEmpty)
        stage.release("H")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: spot.x + 2, y: spot.y - 1)))
        stage.expectAtRest()
    }

    @Test("They work in the grid of a window, too")
    func windowGrid() throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid()
        stage.tap("A")
        let start = try #require(stage.frame?.markedPoint)
        stage.tap("ArrowLeft", "Space")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: start.x - 1, y: start.y)))
    }

    /// Nobody can see yet how far the spot goes.
    @Test("While the window is still searched, an arrow key is one step, however long it is down")
    func searchedWindow() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A")
        stage.press("ArrowRight")
        for _ in 0..<3 { stage.send(.repeated("ArrowRight")) }
        try stage.windows.latest().find()
        #expect(stage.frame?.nudge?.way == [1, 0])
        stage.send(.repeated("ArrowRight"))
        #expect(stage.frame?.nudge?.way == [2, 0])
    }

    @Test("In Continuous Grid, the click goes to the moved spot, and the repeat key repeats it there")
    func continuousGrid() {
        let stage = RuntimeStage(), end = DesktopPoint(x: spot.x + 1, y: spot.y)
        stage.openGrid()
        stage.tap("B", "A", "Y")
        stage.press("H")
        stage.tap("ArrowRight")
        stage.release("H")
        #expect(stage.pointer.primitives == .click(at: end))
        #expect(stage.frame?.stage == .fullGrid && stage.frame?.nudge == nil)
        stage.tap("Tab")
        #expect(stage.pointer.primitives == .click(at: end) + .click(at: end))
    }

    @Test("After a nudge, the next letter chooses in the same cell, and Delete takes the nudge back as one step")
    func goingOn() {
        let stage = grid(after: "AY"), before = stage.frame
        stage.tap("ArrowLeft", "ArrowLeft", "ArrowUp", "Delete")
        #expect(stage.frame?.nudge == nil && stage.frame?.stage == .cellSelected)
        #expect(stage.frame?.reticle == before?.reticle)
        stage.tap("ArrowLeft", "H")
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("The settings decide how far one step goes")
    func stepLength() throws {
        let stage = grid(after: "AY", try .testing(["nudge.step": 4]))
        stage.tap("ArrowLeft")
        #expect(stage.frame?.markedPoint == DesktopPoint(x: middleOfCell.x - 4, y: middleOfCell.y))
        stage.press("ArrowLeft", [.shift])
        #expect(stage.frame?.markedPoint == DesktopPoint(x: middleOfCell.x - 44, y: middleOfCell.y))
    }

    @Test("The spot stays on the display, and one step back leads away from the edge", arguments: [
        // A, A and A choose the point 11 from the left, and Y, Y and Y the point 1,429.
        ("A", "ArrowLeft", "ArrowRight", DesktopPoint(x: 0, y: 7), DesktopPoint(x: 1, y: 7)),
        ("Y", "ArrowRight", "ArrowLeft", DesktopPoint(x: 1_439, y: 893), DesktopPoint(x: 1_438, y: 893)),
    ])
    func edge(letter: String, arrow: String, arrowBack: String, edge: DesktopPoint, end: DesktopPoint) {
        let stage = grid(after: letter + letter)
        stage.press(letter)
        for _ in 0..<12 { stage.tap(arrow) }
        #expect(stage.frame?.markedPoint == edge)
        stage.tap(arrowBack)
        stage.release(letter)
        #expect(stage.pointer.primitives == .click(at: end))
    }

    @Test("Each step moves the click by exactly one point, even if the middle of a field lies between two points")
    func stepsFromHalfPoints() {
        // On this display, the fields are 27 points wide.
        let displays = DisplaySnapshot(generation: 1, displays: [
            DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_728, height: 1_117)),
        ])
        for (letter, start) in [("A", 14.0), ("S", 41), ("D", 68), ("F", 95)] {
            for (arrow, step) in [("ArrowRight", 1.0), ("ArrowLeft", -1)] {
                let clicks = (0...5).map { count -> Double? in
                    let stage = grid(after: "AA", displays: displays)
                    stage.press(letter)
                    for _ in 0..<count { stage.tap(arrow) }
                    #expect(stage.frame?.markedPoint?.x == start + step * Double(count))
                    stage.release(letter)
                    return stage.pointer.location?.x
                }
                #expect(clicks == (0...5).map { start + step * Double($0) })
            }
        }
    }

    @Test("Every press of an arrow key counts, even if the overlay does not show the one before yet")
    func arrowsBeforeTheOverlay() {
        let stage = grid(after: "AY")
        stage.holdFrames()
        stage.tap("ArrowRight", "ArrowRight", "ArrowDown", "Space")
        #expect(stage.pointer.requests.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: middleOfCell.x + 2, y: middleOfCell.y + 1)))
        stage.expectAtRest()
    }

    // MARK: W, A, S and D

    @Test("W, A, S and D nudge once a click key has been down for 180 milliseconds, if the settings permit that",
          arguments: [
        ("Return", true, true), ("Space", true, true), ("X", true, true), ("H", true, false),
        ("Return", false, false),
    ])
    func letters(heldKey: String, isPermitted: Bool, moves: Bool) throws {
        let stage = grid(after: "AY", try .testing(["nudge.wasd": .boolean(isPermitted)]))
        stage.press(heldKey)
        let frame = stage.frame
        stage.advance(by: .milliseconds(180) - .nanoseconds(1))
        stage.tap("W")
        #expect(stage.frame == frame)
        stage.advance(by: .nanoseconds(1))
        // The overlay shows at once that the spot can move now.
        #expect(stage.frame?.content == (moves ? .nudge : .grid(.resolved)))
        for (key, count) in [("W", 1), ("A", 2), ("S", 3), ("D", 5)] {
            for _ in 0..<count { #expect(stage.press(key) == .consume && stage.release(key) == .consume) }
        }
        #expect(stage.frame?.nudge?.way == (moves ? [3, 2] : nil))
        #expect(stage.pointer.requests.isEmpty)
        // Once the key is up, the letters choose again.
        stage.tap("Delete")
        stage.release(heldKey)
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("They work in the grid of a window, too")
    func lettersInAWindow() throws {
        let stage = RuntimeStage(try .testing(["nudge.wasd": true]))
        try stage.openWindowGrid()
        stage.tap("A")
        let start = try #require(stage.frame?.markedPoint)
        stage.press("Space")
        stage.advance(by: .milliseconds(180))
        stage.tap("A", "S", "S")
        stage.release("Space")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: start.x - 1, y: start.y + 2)))
    }

    /// None of W, A, S and D is a grid key here.
    private static let gridWithoutThem: [SettingsPlace: JSONValue] = [
        "grid.keys": ["1 2 3 4", "5 6 7 8", "9 0 Minus Equal", "Semicolon Quote Comma Period"], "nudge.wasd": true,
    ]

    /// Command-Space opens a link in a new tab. Command-W would close the tab in front.
    @Test("They nudge also if they are no grid keys and Control, Option or Command is held",
          arguments: [KeyModifier.control, .option, .command], [true, false])
    func lettersWithAModifier(modifier: KeyModifier, clicksAreOn: Bool) throws {
        let stage = grid(after: "", try .testing(Self.gridWithoutThem), clicksAreOn: clicksAreOn)
        #expect(stage.press("W", [modifier]) == .passThrough && stage.release("W", [modifier]) == .passThrough)
        stage.press("Space", [modifier])
        stage.advance(by: .milliseconds(180))
        for key in ["W", "S", "S", "A", "D", "D"] {
            #expect(stage.press(key, [modifier]) == .consume && stage.release(key, [modifier]) == .consume)
        }
        #expect(stage.frame?.nudge?.way == [1, 1])
        stage.release("Space", [modifier])
        #expect(stage.pointer.primitives == (clicksAreOn ? .click(at: DesktopPoint(x: 721, y: 451)) : []))
        #expect((stage.frame == nil) == clicksAreOn)
        #expect(stage.press("W", [modifier]) == .passThrough)
    }

    @Test("Behind a key that waits for the click, they wait too, with a modifier as without one",
          arguments: [[], [.command]] as [Set<KeyModifier>])
    func lettersBehindAKeyThatWaits(modifiers: Set<KeyModifier>) throws {
        let stage = grid(after: "", try .testing(Self.gridWithoutThem))
        stage.tap("B", "1", "5")
        stage.press("Space")
        stage.advance(by: .milliseconds(180))
        let spot = stage.frame?.markedPoint
        // The first key of the next spot.
        stage.tap("2")
        #expect(stage.press("W", modifiers) == .consume && stage.release("W", modifiers) == .consume)
        stage.release("Space")
        #expect(stage.pointer.primitives.first == spot.map { .move(to: $0) })
        #expect(stage.frame?.stage == .rowSelected)
    }

    /// Free Mode has another key for up here. But the click can still fail, so the app in front does not get W either.
    @Test("If Free Mode opens after the click, the keys that come behind M nudge no more, with a modifier or without",
          arguments: [[], [.command]] as [Set<KeyModifier>])
    func lettersBeforeFreeMode(modifiers: Set<KeyModifier>) throws {
        let settings = Self.gridWithoutThem.merging(["freeMode.keys.up": "I"]) { $1 }
        let stage = grid(after: "15", try .testing(settings)), start = try #require(stage.frame?.markedPoint)
        stage.press("Space", modifiers)
        stage.advance(by: .milliseconds(180))
        stage.tap("W", with: modifiers)
        stage.tap("M", with: modifiers)
        #expect(stage.press("W", modifiers) == .consume && stage.release("W", modifiers) == .consume)
        #expect(stage.frame?.nudge?.way == [0, -1])
        stage.release("Space", modifiers)
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: start.x, y: start.y - 1)))
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("If the drag key is one of them, it nudges while a click key is held, and drags at any other time")
    func dragKeyThatNudges() throws {
        let settings = Self.gridWithoutThem.merging(["drag.key": "D", "freeMode.keys.right": "ArrowRight"]) { $1 }
        let stage = grid(after: "1", try .testing(settings))
        stage.press("Space")
        stage.tap("D")
        #expect(stage.frame?.nudge == nil && stage.frame?.dragStatus == nil)
        stage.advance(by: .milliseconds(180))
        stage.tap("D", "D")
        #expect(stage.frame?.nudge?.way == [2, 0] && stage.frame?.dragStatus == nil)
        stage.tap("Delete")
        stage.release("Space")
        stage.tap("D")
        #expect(stage.frame?.dragPhase == "Holding the item" && stage.pointer.heldButtons == [.primary])
    }

    /// The letters of two spots overlap: S goes down before H is up.
    @Test("In Continuous Grid, they nudge until the click, and then choose again, also if the last one is still down")
    func lettersAfterTheClick() throws {
        let stage = grid(after: "BAY", try .testing(["nudge.wasd": true])), second = grid(after: "SDF")
        stage.press("Space")
        stage.advance(by: .milliseconds(180))
        #expect(stage.frame?.content == .nudge)
        stage.tap("D")
        #expect(stage.frame?.nudge?.way == [1, 0])
        stage.release("Space")
        stage.tap("A", "Y")
        for event in [KeyEvent.down("H"), .down("S"), .up("H"), .up("S")] { stage.send(event) }
        stage.tap("D", "F")
        #expect(stage.pointer.primitives
            == .click(at: DesktopPoint(x: middleOfCell.x + 1, y: middleOfCell.y)) + .click(at: spot)
                + second.pointer.primitives)
        #expect(stage.frame?.stage == .fullGrid)
    }

    @Test("The settings decide how long that is, and another click key begins the time again")
    func holdTime() throws {
        let settings = try RuntimeSettings.testing(["nudge.wasd": true, "nudge.holdMilliseconds": 420])
        let stage = grid(after: "AY", settings)
        stage.press("Space")
        stage.advance(by: .milliseconds(400))
        stage.tap("Delete")
        stage.release("Space")
        stage.press("Return")
        stage.advance(by: .milliseconds(419))
        #expect(stage.frame?.content == .grid(.resolved))
        stage.advance(by: .milliseconds(1))
        #expect(stage.frame?.content == .nudge)
    }

    /// After 180 ms, the letters nudge.
    @Test("Once Delete has taken the click back, these letters choose, however long its key stays down",
          arguments: [100, 300])
    func lettersAfterDelete(milliseconds: Int) throws {
        let stage = grid(after: "AY", try .testing(["nudge.wasd": true])), other = grid(after: "AYS")
        stage.press("Space")
        stage.advance(by: .milliseconds(milliseconds))
        stage.tap("Delete")
        stage.advance(by: .milliseconds(400))
        #expect(stage.frame?.content == .grid(.cellSelected))
        stage.tap("S")
        #expect(stage.pointer.primitives == other.pointer.primitives && !stage.pointer.primitives.isEmpty)
    }

    @Test("A timer that fires too early waits for the rest of the time")
    func earlyTimer() throws {
        let stage = grid(after: "AY", try .testing(["nudge.wasd": true]))
        stage.press("Space")
        stage.advanceWithoutTimers(by: .milliseconds(179))
        stage.timers.nudge.fireNext()
        #expect(stage.frame?.content == .grid(.resolved))
        #expect(stage.timers.nudge.delays == [Duration.milliseconds(1).nanoseconds])
        stage.advance(by: .milliseconds(1))
        #expect(stage.frame?.content == .nudge)
    }

    @Test("If the key comes up just before the timer fires, it clicks as usual")
    func releaseAtTheBeginning() throws {
        let stage = grid(after: "AY", try .testing(["nudge.wasd": true]))
        stage.press("Space")
        stage.advanceWithoutTimers(by: .milliseconds(180))
        let lateTimer = try #require(stage.timers.nudge.takeNext())
        stage.release("Space")
        lateTimer()
        #expect(!stage.screen.frames.contains { $0.content == .nudge })
        #expect(stage.pointer.primitives == .click(at: middleOfCell))
        stage.expectAtRest()
    }

    // MARK: While a key is down that will click

    @Test("The other keys of the grid do nothing then", arguments: ["H", "Space"], [
        "J", "B", "PageUp", "PageDown", "V", "Return", "Z", "RightBracket",
    ])
    func otherKeys(heldKey: String, key: String) {
        let stage = grid(after: "AY", displays: .twoDisplays)
        stage.press(heldKey)
        stage.tap("ArrowRight")
        let frame = stage.frame
        #expect(stage.press(key) == .consume)
        #expect(stage.release(key) == .consume)
        #expect(stage.frame == frame && stage.pointer.requests.isEmpty)
    }

    @Test("The held key clicks its own way, where the spot is at its release", arguments: [
        ("H", spot, PointerButton.primary, 1), ("Return", middleOfCell, .primary, 1),
        ("Space", middleOfCell, .primary, 1),
        ("Z", middleOfCell, .primary, 2), ("N", middleOfCell, .secondary, 1), ("X", middleOfCell, .middle, 1),
    ])
    func release(key: String, start: DesktopPoint, button: PointerButton, count: Int) {
        let stage = grid(after: "AY")
        stage.press(key)
        stage.tap("ArrowRight")
        stage.release(key)
        #expect(stage.pointer.primitives
            == .click(button, count: count, at: DesktopPoint(x: start.x + 1, y: start.y)))
        stage.expectAtRest()
    }

    @Test("If the key comes up before the last step is on screen, the click waits for that. Other keys change nothing",
          arguments: ["", "ArrowRight", "Delete", "V", "PageDown", "PageUp", "B", "J", "Space", "U"])
    func releaseBeforeTheOverlay(nextKey: String) {
        let stage = grid(after: "AY")
        stage.press("H")
        stage.holdFrames()
        stage.tap("ArrowRight")
        stage.release("H")
        if !nextKey.isEmpty { stage.tap(nextKey) }
        #expect(stage.pointer.requests.isEmpty && stage.frame?.stage == .resolved)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: spot.x + 1, y: spot.y)))
        stage.expectAtRest()
    }

    @Test("Delete takes back that key, with its click and all steps since then. Everything before it stays",
          arguments: ["H", "Space", "Z", "Return"], [false, true])
    func delete(heldKey: String, isContinuous: Bool) {
        for (stepsBefore, stepsSince) in [(0, 0), (0, 2), (3, 0), (3, 2)] {
            let stage = grid(after: isContinuous ? "BAY" : "AY")
            for _ in 0..<stepsBefore { stage.tap("ArrowLeft") }
            let before = stage.frame
            stage.press(heldKey)
            for _ in 0..<stepsSince { stage.tap("ArrowRight") }
            stage.tap("Delete")
            #expect(stage.frame?.with(\.presentationGeneration, 0) == before?.with(\.presentationGeneration, 0))
            stage.release(heldKey)
            #expect(stage.pointer.events.isEmpty)
            // The same key can click now.
            stage.tap(heldKey)
            let middle = DesktopPoint(x: middleOfCell.x - Double(stepsBefore), y: middleOfCell.y)
            #expect(stage.pointer.primitives
                == .click(count: heldKey == "Z" ? 2 : 1, at: heldKey == "H" ? spot : middle))
        }
    }

    @Test("Escape closes the grid, and the held key then clicks nothing", arguments: ["H", "Space"])
    func escape(heldKey: String) {
        let stage = grid(after: "AY")
        stage.press(heldKey)
        stage.tap("ArrowRight", "Escape")
        #expect(stage.release(heldKey) == .consume)
        #expect(stage.pointer.requests.isEmpty)
        stage.expectAtRest()
    }

    @Test("While clicks are off, the spot moves too, and the release only shows it")
    func clicksOff() {
        let stage = grid(after: "AY", clicksAreOn: false)
        stage.press("H")
        stage.tap("ArrowRight")
        let nudged = stage.frame
        stage.release("H")
        #expect(stage.frame?.content == .nudge && stage.frame?.markedPoint == DesktopPoint(x: spot.x + 1, y: spot.y))
        #expect(stage.frame?.reticle == nudged?.reticle && stage.pointer.requests.isEmpty)
        stage.tap("ArrowRight")
        #expect(stage.frame?.markedPoint == DesktopPoint(x: spot.x + 2, y: spot.y))
    }

    // MARK: Helpers

    /// The grid after these letters. No key is down.
    private func grid(
        after letters: String, _ settings: RuntimeSettings = .testing, displays: DisplaySnapshot = .oneDisplay,
        clicksAreOn: Bool = true
    ) -> RuntimeStage {
        let stage = RuntimeStage(settings, displays: displays, clicksAreOn: clicksAreOn)
        stage.openGrid()
        for letter in letters { stage.tap(String(letter)) }
        return stage
    }
}

/// The spot of A, Y and H on the display of 1440 by 900 points.
private let spot = DesktopPoint(x: 1384, y: 21)
/// The middle of the cell of A and Y.
private let middleOfCell = DesktopPoint(x: 1395, y: 28)
