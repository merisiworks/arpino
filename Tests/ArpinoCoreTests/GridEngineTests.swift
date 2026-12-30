import Testing
@testable import ArpinoCore

// The grid without a display: which spot the keys choose, and what happens there.

/// The event means nothing now, so nothing changes.
private func expectRefused(
    _ event: GridEvent, _ grid: inout GridEngine, sourceLocation: SourceLocation = #_sourceLocation
) {
    let before = grid.snapshot, decision = grid.handle(event)
    #expect(!decision.accepted && decision.snapshot == before, "\(event)", sourceLocation: sourceLocation)
}

// MARK: Choosing

@Test("The first key chooses a row, the second a cell of it, the third a point of that cell")
func threeKeysChooseSpot() {
    var grid = GridEngine()
    #expect(grid.snapshot == .fullGrid && !grid.hasChoice)

    let row = grid.handle(.selectionKey("A"))
    #expect(row.accepted && row.snapshot.stage == .rowSelected)
    #expect(row.snapshot.selectedRegion == NormalizedGridRect(x: 0, y: 0, width: 1, height: 1.0 / 16))
    #expect(row.snapshot.subgridRegion == nil)
    #expect(row.snapshot.reticle == NormalizedGridPoint(x: 0.5, y: 0.5 / 16))

    let cell = grid.handle(.selectionKey("Y"))
    #expect(cell.accepted && cell.snapshot.stage == .cellSelected)
    #expect(cell.snapshot.selectedRegion == NormalizedGridRect(x: 15.0 / 16, y: 0, width: 1.0 / 16, height: 1.0 / 16))
    #expect(cell.snapshot.subgridRegion == cell.snapshot.selectedRegion)
    #expect(cell.snapshot.reticle == NormalizedGridPoint(x: 15.5 / 16, y: 0.5 / 16))
    #expect(grid.hasChoice && !grid.isFinal)

    let point = grid.handle(.selectionKey("H"))
    #expect(point.accepted && point.snapshot.stage == .resolved && grid.isFinal)
    #expect(point.snapshot.selectedRegion
        == NormalizedGridRect(x: 61.0 / 64, y: 1.0 / 64, width: 1.0 / 64, height: 1.0 / 64))
    #expect(point.snapshot.subgridRegion == cell.snapshot.selectedRegion)
    #expect(point.snapshot.reticle == NormalizedGridPoint(x: 61.5 / 64, y: 1.5 / 64))
}

@Test("Every three keys choose a point of their own")
func everyThreeKeys() {
    let keys = GridKeyMatrix.defaults.keys
    var wrong: [String] = []
    for row in 0..<16 {
        for column in 0..<16 {
            for point in 0..<16 {
                var grid = GridEngine()
                let pressed = [keys[row], keys[column], keys[point]]
                for key in pressed { _ = grid.handle(.selectionKey(key)) }
                let x = Double(column * 4 + point % 4), y = Double(row * 4 + point / 4)
                if grid.snapshot.reticle != NormalizedGridPoint(x: (x + 0.5) / 64, y: (y + 0.5) / 64)
                    || grid.snapshot.selectedRegion
                        != NormalizedGridRect(x: x / 64, y: y / 64, width: 1.0 / 64, height: 1.0 / 64) {
                    wrong.append(pressed.joined(separator: " "))
                }
            }
        }
    }
    #expect(wrong == [])
}

@Test("The grid of a window has fewer rows and columns, so that its cells do not get too small")
func windowGrid() throws {
    let display = DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_440, height: 900))
    let displays = DisplaySnapshot(generation: 1, displays: [display])
    func resolution(_ width: Double, _ height: Double) throws -> GridResolution {
        GridResolution(for: try OverlayGeometry(
            window: 1, frame: DesktopRect(x: 0, y: 0, width: width, height: height), on: displays))
    }
    #expect(try resolution(300, 120) == GridResolution(columns: 3, rows: 2))
    // Smaller cells would have no room for their letters.
    #expect(try resolution(240, 40) == GridResolution(columns: 3, rows: 1))
    #expect(try resolution(40, 850) == GridResolution(columns: 1, rows: 15))
    #expect(try resolution(1_440, 250) == GridResolution(columns: 16, rows: 4))
    #expect(try resolution(670, 505) == GridResolution(columns: 7, rows: 9))
    #expect(try resolution(1_440, 900) == .display)
    #expect(GridResolution(for: OverlayGeometry(display: display)) == .display)

    var grid = GridEngine(gridResolution: GridResolution(columns: 4, rows: 5))
    expectRefused(.selectionKey("H"), &grid) // there is no sixth row
    #expect(grid.handle(.selectionKey("G")).snapshot.selectedRegion
        == NormalizedGridRect(x: 0, y: 4.0 / 5, width: 1, height: 1.0 / 5))
    expectRefused(.selectionKey("G"), &grid) // there is no fifth column
    #expect(grid.handle(.selectionKey("F")).snapshot.selectedRegion
        == NormalizedGridRect(x: 3.0 / 4, y: 4.0 / 5, width: 1.0 / 4, height: 1.0 / 5))
    // Each cell has 16 points in every grid.
    #expect(grid.handle(.selectionKey("Y")).snapshot.reticle == NormalizedGridPoint(x: 15.5 / 16, y: 19.5 / 20))
}

@Test("Other keys and a fourth key choose nothing")
func keysThatChooseNothing() {
    var grid = GridEngine()
    expectRefused(.selectionKey("Z"), &grid)
    grid.choose("ASD")
    expectRefused(.selectionKey("F"), &grid)
}

@Test("Delete takes back one key at a time")
func undoTakesBackOneKey() {
    var grid = GridEngine()
    expectRefused(.undo, &grid)
    grid.choose("ASD")
    for keys in ["AS", "A", ""] {
        let undone = grid.handle(.undo)
        #expect(undone.accepted && undone.snapshot == GridEngine.after(keys).snapshot)
    }
}

// MARK: A click key

@Test("A click key takes the middle of what is chosen so far. Then no letter counts, and Delete goes back to before",
      arguments: ["", "A", "AS", "ASD"])
func takingTheSpot(_ keys: String) {
    var grid = GridEngine.after(keys)
    let before = grid.snapshot, spot = before.reticle ?? NormalizedGridPoint(x: 0.5, y: 0.5)
    #expect(grid.clickSpot == spot)

    grid.take()
    #expect(grid.snapshot.stage == .resolved && grid.snapshot.reticle == spot && grid.clickSpot == spot)
    // The overlay marks the part of the grid whose middle this is.
    #expect(grid.snapshot.selectedRegion == before.selectedRegion ?? .full)
    for event in [GridEvent.selectionKey("S"), .toggleContinuousGrid] { expectRefused(event, &grid) }

    #expect(grid.handle(.undo).snapshot == before)
}

// MARK: The action

@Test("The keys for the action, the button and the number of clicks change what the confirm key does, at any time",
      arguments: ["", "A", "AS", "ASD"])
func changingTheAction(_ keys: String) {
    var grid = GridEngine.after(keys)
    let spot = grid.snapshot.reticle
    #expect(grid.pointerSelection.action == .primaryClick)
    #expect((0..<5).map { _ in grid.handle(.cycleButton).snapshot.pointerSelection.button }
        == [.secondary, .middle, .back, .forward, .primary])
    #expect((0..<3).map { _ in grid.handle(.cycleClickCount).snapshot.pointerSelection.clickCount }
        == [.two, .three, .one])

    _ = grid.handle(.cycleButton)
    let double = grid.handle(.cycleClickCount)
    #expect(double.accepted && double.snapshot.pointerSelection.action == .click(.secondary, .two))

    #expect(grid.handle(.cycleAction).snapshot.pointerSelection.action == .move)
    // A move has no button and no number of clicks.
    expectRefused(.cycleButton, &grid)
    expectRefused(.cycleClickCount, &grid)
    // The click comes back as it was.
    #expect(grid.handle(.cycleAction).snapshot.pointerSelection == double.snapshot.pointerSelection)
    #expect(grid.snapshot.reticle == spot)
}

// MARK: Starting over

@Test("Continuous Grid begins each time with the whole grid, and the action stays")
func continuousGrid() {
    var grid = GridEngine.after("A")
    let selection = grid.handle(.cycleButton).snapshot.pointerSelection
    let on = grid.handle(.toggleContinuousGrid)
    #expect(on.accepted && on.snapshot.isContinuous)
    #expect(on.snapshot.stage == .fullGrid && on.snapshot.selectedRegion == nil)

    grid.choose("ASD")
    grid.startOver()
    #expect(grid.snapshot == on.snapshot)
    #expect(grid.pointerSelection == selection)

    let off = grid.handle(.toggleContinuousGrid)
    #expect(off.accepted && !off.snapshot.isContinuous)
    #expect(off.snapshot.stage == .fullGrid && off.snapshot.pointerSelection == selection)

    _ = grid.handle(.toggleContinuousGrid)
    grid.choose("ASD")
    let spot = grid.clickSpot
    grid.endContinuousGrid()
    #expect(!grid.isContinuous && grid.clickSpot == spot, "a drag ends it and takes what is chosen")
}

/// While clicks are off, nothing opens the next grid.
@Test("At a final spot, the next letter of Continuous Grid begins the next spot, and B still ends it", arguments: [
    ("ASD", false), ("ASD", true), ("AS", true), ("", true),
])
func finalSpotInContinuousGrid(keys: String, isTaken: Bool) {
    var grid = GridEngine()
    _ = grid.handle(.toggleContinuousGrid)
    let whole = grid.snapshot
    grid.choose(keys)
    if isTaken { grid.take() }
    var next = grid, off = grid
    #expect(next.handle(.selectionKey("F")).accepted && !next.isFinal && next.isContinuous)
    let first = GridEngine.after("F").snapshot
    #expect(next.snapshot.stage == first.stage && next.snapshot.selectedRegion == first.selectedRegion)
    #expect(next.handle(.undo).snapshot == whole)
    #expect(off.handle(.toggleContinuousGrid).snapshot == GridEngine().snapshot)
}

// MARK: Nudge

/// The grid covers this display of 1440 by 900 points.
private let display = OverlayGeometry(display: DisplaySnapshot.oneDisplay.displays[0])

private func point(_ x: Double, _ y: Double) throws -> NormalizedGridPoint {
    try #require(display.gridPoint(at: DesktopPoint(x: x, y: y)))
}

@Test("At every stage, a nudge moves the spot where a click key would click", arguments: [
    ("", 720.0, 450.0), ("A", 720, 28), ("AY", 1_395, 28), ("AYH", 1_384, 21),
])
func nudge(_ keys: String, x: Double, y: Double) throws {
    var grid = GridEngine.after(keys)
    let before = grid.snapshot
    let first = grid.nudge(.right, by: 1, in: display)
    #expect(try first.accepted && first.snapshot.reticle == point(x + 1, y))
    #expect(first.snapshot.nudge?.way == [1, 0])
    #expect(first.snapshot.stage == before.stage && first.snapshot.selectedRegion == before.selectedRegion)

    let second = grid.nudge(.down, by: 10, in: display)
    #expect(try second.snapshot.reticle == point(x + 1, y + 10) && grid.clickSpot == second.snapshot.reticle)
    #expect(second.snapshot.nudge?.way == [1, 10])
    #expect(second.snapshot.nudge?.entryID == first.snapshot.nudge?.entryID, "it is still the same nudge")

    // Delete takes all its steps back at once, also after a click key.
    var taken = grid
    taken.take()
    #expect(taken.clickSpot == grid.clickSpot)
    #expect(taken.handle(.undo).snapshot == before && grid.handle(.undo).snapshot == before)
}

@Test("After a nudge, the next letter chooses in the same part of the grid as before it", arguments: ["", "A", "AS"])
func letterAfterANudge(_ keys: String) {
    var grid = GridEngine.after(keys)
    grid.nudge(.down, by: 300, in: display)
    #expect(grid.handle(.selectionKey("D")).snapshot == GridEngine.after(keys + "D").snapshot)
}

@Test("The first step can also begin at a control, and before any step the overlay already shows the nudge")
func beginningOfANudge() throws {
    var grid = GridEngine.after("AY")
    let spot = grid.clickSpot, begun = grid.beginNudge()
    #expect(begun.accepted && begun.snapshot.reticle == spot && begun.snapshot.stage == .cellSelected)
    #expect(begun.snapshot.nudge?.way == [0, 0])
    #expect(!grid.beginNudge().accepted)

    let first = grid.nudge(.left, by: 3, from: DesktopPoint(x: 200, y: 100), in: display).snapshot
    #expect(try first.reticle == point(197, 100) && first.nudge?.way == [-3, 0])
    let second = grid.nudge(.left, by: 3, in: display).snapshot
    #expect(try second.reticle == point(194, 100) && second.nudge?.way == [-6, 0])
    // The steps before do not count for another control.
    let other = grid.nudge(.right, by: 1, from: DesktopPoint(x: 300, y: 50), in: display).snapshot
    #expect(try other.reticle == point(301, 50) && other.nudge?.way == [1, 0])
}

@Test("A nudge stops at the edge and counts only the points that it has moved")
func nudgeStopsAtEdge() throws {
    var grid = GridEngine.after("AAA")
    // A click at this spot lands at (11, 7).
    let first = grid.nudge(.left, by: 8, in: display)
    #expect(try first.snapshot.reticle == point(3, 7) && first.snapshot.nudge?.way == [-8, 0])
    let reached = grid.nudge(.left, by: 8, in: display)
    #expect(try reached.snapshot.reticle == point(0, 7) && reached.snapshot.nudge?.way == [-11, 0])

    let stopped = grid.nudge(.left, by: 8, in: display)
    #expect(!stopped.accepted && stopped.snapshot == reached.snapshot)

    // The other edge stops it too. The way back counts from where the nudge has begun.
    #expect(grid.nudge(.up, by: 8, in: display).snapshot.nudge?.way == [-11, -7])
    #expect(!grid.nudge(.left, by: 8, in: display).accepted && grid.clickSpot == NormalizedGridPoint(x: 0, y: 0))
    #expect(grid.nudge(.right, by: 12, in: display).snapshot.nudge?.way == [1, -7])
}

@Test("If a control lies at the edge, the first step shows the nudge there, although the spot cannot move")
func nudgeBeginsAtEdge() throws {
    var grid = GridEngine.after("AY")
    let first = grid.nudge(.left, by: 1, from: DesktopPoint(x: 0, y: 100), in: display)
    #expect(try first.accepted && first.snapshot.reticle == point(0, 100) && first.snapshot.nudge?.way == [0, 0])
    #expect(!grid.nudge(.left, by: 1, in: display).accepted)
}

@Test("Many steps add up without an error")
func nudgeCountsPoints() throws {
    var grid = GridEngine.after("ASD")
    for _ in 0..<700 { grid.nudge(.right, by: 1, in: display) }
    #expect(try grid.snapshot.nudge?.way == [700, 0] && grid.snapshot.reticle == point(846, 7))
}

@Test("Steps of less than a point add up too")
func nudgeCountsPartsOfPoints() {
    var grid = GridEngine.after("ASD")
    let places = (0..<4).map { _ in
        grid.nudge(.right, by: 0.25, in: display).snapshot.reticle.map(display.desktopPoint(at:))?.x
    }
    #expect(places == [146, 147, 147, 147] && grid.snapshot.nudge?.way == [1, 0])
}
