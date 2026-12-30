import Testing
@testable import ArpinoCore

/// From the chosen spot to a suggestion. With Guided, the last letter does not click. Its release starts a search, and
/// the person first sees what is near. What a click key does then is in `SuggestionClickTests`.
@Suite("Guided looks for a control near the spot")
struct GuidedSearchTests {
    // MARK: The search

    @Test("The release of the last letter starts a search in its small cell, and clicks nothing")
    func search() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        #expect(stage.frame?.guidance?.state == .awaitingRelease && stage.guided.searches.isEmpty)
        stage.release("H")
        #expect(stage.frame?.guidance?.state == .searching && stage.guided.searches.count == 1)
        let query = try stage.guided.latest().query
        #expect(query.kind == .automatic && query.anchor == spot)
        #expect(query.area == DesktopRect(x: 1372.5, y: 14.0625, width: 22.5, height: 14.0625))
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("Before the last letter, a click key clicks the middle of what is chosen and starts no search", arguments: [
        ("", "Space", DesktopPoint(x: 720, y: 450)), ("A", "Return", DesktopPoint(x: 720, y: 28)),
        ("AY", "Space", middleOfCell), ("AY", "Z", middleOfCell),
    ])
    func middle(letters: String, key: String, middle: DesktopPoint) {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        for letter in letters { stage.tap(String(letter)) }
        stage.tap(key)
        #expect(stage.guided.searches.isEmpty)
        #expect(stage.pointer.primitives == .click(count: key == "Z" ? 2 : 1, at: middle))
        stage.expectAtRest()
    }

    @Test("If the arrow keys move the spot, Guided suggests nothing, and the release of the last letter clicks nothing")
    func nudge() {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.tap("ArrowRight")
        #expect(stage.frame?.content == .nudge && stage.frame?.guidance == nil)
        stage.release("H")
        #expect(stage.guided.searches.isEmpty && stage.pointer.requests.isEmpty)
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: spot.x + 1, y: spot.y)))
        stage.expectAtRest()
    }

    // MARK: Its answer

    @Test("The overlay outlines the control and names the key that clicks it")
    func suggestion() throws {
        let stage = searchingStage(try .testing(["actions.click": "I"]))
        try stage.findButton()
        let frame = try #require(stage.frame), guidance = try #require(frame.guidance)
        let button = ManualGuidedSearches.button
        #expect(guidance.state == .proposed && guidance.choiceCount == nil)
        #expect(guidance.proposedPoint == frame.geometry.gridPoint(at: button.point))
        #expect(guidance.proposedControl == frame.geometry.gridRect(over: button.frame))
        #expect(frame.statusText.hasPrefix("Target found · I to click"))
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("If there is nothing to suggest, the overlay says why, and a click key takes the exact spot", arguments: [
        (.noCandidate, .nothingInCell), (.found([], isComplete: true), .nothingInCell),
        (.outsideFrontWindow, .outsideFrontWindow), (.incomplete, .incomplete), (.unavailable, .unavailable),
    ] as [(GuidedTargetQueryOutcome, OverlayGuidanceState)])
    func nothing(answer: GuidedTargetQueryOutcome, state: OverlayGuidanceState) throws {
        let stage = searchingStage()
        try stage.guided.latest().end(answer)
        #expect(stage.frame?.guidance?.state == state && stage.pointer.requests.isEmpty)
        stage.tap("Space")
        #expect(stage.guided.checks.isEmpty && stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("The pointer goes only to a whole point of the control in the small cell", arguments: [
        (DesktopPoint(x: 1394, y: 21), true, "the last point of the cell"),
        (DesktopPoint(x: 1395, y: 21), false, "beside the cell"), (DesktopPoint(x: 1384, y: 14), false, "above it"),
        (DesktopPoint(x: 1384.5, y: 21), false, "between two points"),
        (DesktopPoint(x: 1379, y: 21), false, "beside the control"),
    ])
    func reach(point: DesktopPoint, isReached: Bool, place: String) throws {
        let stage = searchingStage()
        try stage.guided.latest().find(DesktopRect(x: 1380, y: 5, width: 60, height: 40), at: point)
        #expect(stage.frame?.guidance?.state == (isReached ? .proposed : .nothingInCell), "\(place)")
    }

    @Test("Each search has one answer. Another one changes nothing")
    func secondAnswer() throws {
        let stage = searchingStage(), search = try stage.guided.latest()
        search.end(.noCandidate)
        let frame = stage.frame
        search.findButton()
        #expect(stage.frame == frame)
    }

    // MARK: What the next key does

    @Test("Another letter, B and Tab change nothing at a suggestion", arguments: ["J", "B", "Tab"])
    func otherKeys(key: String) throws {
        let stage = searchingStage()
        try stage.findButton()
        let frame = stage.frame
        stage.tap(key)
        #expect(stage.frame == frame && stage.guided.checks.isEmpty && stage.pointer.requests.isEmpty)
    }

    @Test("Delete takes back the last letter and its search or suggestion", arguments: [true, false])
    func delete(isFound: Bool) throws {
        let stage = searchingStage(), search = try stage.guided.latest(), attempt = search.query.attempt
        if isFound { search.findButton() }
        stage.meanwhile(.down("Delete"))
        #expect(stage.frame?.stage == .cellSelected && stage.frame?.guidance == nil)
        #expect(stage.guided.endedAttempts.contains(attempt))

        let frame = stage.frame
        search.findButton()
        #expect(stage.frame == frame)
        stage.tap("J")
        #expect(stage.guided.searches.count == 2 && stage.frame?.guidance?.state == .searching)
    }

    // MARK: C

    @Test("C looks for controls around the middle of what is chosen, also with Guided off", arguments: [
        // To each side, 400 points around the middle of the row, and 80 around the middle of the cell.
        ("A", DesktopPoint(x: 720, y: 28), DesktopRect(x: 320, y: 0, width: 800, height: 428)),
        ("AY", DesktopPoint(x: 1395, y: 28), DesktopRect(x: 1315, y: 0, width: 125, height: 108)),
    ])
    func assist(letters: String, middle: DesktopPoint, area: DesktopRect) throws {
        let stage = RuntimeStage()
        stage.openGrid()
        for letter in letters { stage.tap(String(letter)) }
        stage.tap("C")
        #expect(stage.frame?.guidance?.state == .searching && stage.guided.searches.count == 1)
        let query = try stage.guided.latest().query
        #expect(query.kind == .manual && query.anchor == middle && query.area == area)
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("In the grid of a window, a row is shorter, and C looks as far as its corners")
    func assistInAWindow() throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid()
        stage.tap("A", "C")
        let query = try stage.guided.latest().query
        // The row is 720 points wide and 56.25 high.
        #expect(query.area.maxY == 128 + (720.0 * 720 + 56.25 * 56.25).squareRoot() / 2)
        #expect(query.area.x == ManualWindow.frame.x && query.area.maxX == ManualWindow.frame.maxX)
    }

    @Test("While the last letter is down, C makes its release search instead of clicking")
    func assistBeforeTheRelease() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.tap("C")
        #expect(stage.frame?.guidance?.state == .awaitingRelease && stage.guided.searches.isEmpty)
        stage.release("H")
        #expect(stage.guided.searches.map(\.query.anchor) == [spot] && stage.pointer.requests.isEmpty)
    }

    @Test("After a search, C looks further around the same spot, as often as the person wants. It never clicks",
          arguments: [true, false])
    func assistAgain(isFound: Bool) throws {
        let stage = searchingStage(), first = try stage.guided.latest()
        if isFound { first.findButton() } else { first.end(.noCandidate) }
        for _ in 0..<2 {
            stage.tap("C")
            let search = try stage.guided.latest()
            #expect(search.query == GuidedTargetQuery(
                attempt: search.query.attempt, kind: .manual, anchor: spot,
                area: DesktopRect(x: 1304, y: 0, width: 136, height: 101)))
            #expect(stage.guided.running.map(\.query) == [search.query])
            // The search before does not count anymore.
            first.findButton()
            #expect(stage.frame?.guidance?.state == .searching)
            search.end(.noCandidate)
            #expect(stage.frame?.guidance?.state == .noCandidate)
        }
        #expect(stage.guided.checks.isEmpty && stage.pointer.requests.isEmpty)
    }

    @Test("If C finds several controls, the nearest one is suggested first, and Tab goes to the next")
    func assistFindsSeveral() throws {
        let stage = searchingStage()
        try stage.guided.latest().end(.noCandidate)
        stage.tap("C")
        let controls = try stage.guided.latest().findThree()
        #expect(stage.frame?.guidance?.choiceNumber == 1 && stage.frame?.guidance?.choiceCount == 3)
        stage.tap("Tab", "Space")
        #expect(stage.guided.checks.map(\.control) == [controls[1]])
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: controls[1].target))
        stage.expectAtRest()
    }

    @Test("C asks for more than the search of the last grid key, so it takes the place of that search",
          arguments: [true, false])
    func assistDuringTheSearch(keyIsUp: Bool) throws {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        if keyIsUp { stage.release("H") }
        stage.tap("C")
        let search = try stage.guided.latest()
        if !keyIsUp { stage.release("H") }
        #expect(search.query.kind == .manual && stage.guided.running.map(\.query) == [search.query])
        #expect(stage.frame?.guidance?.state == .searching)
        try stage.findButton()
        #expect(stage.frame?.guidance?.state == .proposed && stage.pointer.requests.isEmpty)
    }

    @Test("After C and an arrow key, the letters still choose in the small grid of the cell")
    func letterAfterAssist() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        let layout = stage.frame?.layout
        stage.tap("C")
        try stage.guided.latest().end(.noCandidate)
        stage.tap("ArrowRight")
        #expect(stage.frame?.layout == layout && stage.frame?.guidance == nil)
        stage.tap("H")
        #expect(stage.pointer.primitives == .click(at: spot))
    }

    /// When C has nothing to look for, or something else is going on.
    enum Moment: CaseIterable { case wholeGrid, continuousGrid, itsOwnSearch, click }

    @Test("At any other time, C does nothing", arguments: Moment.allCases)
    func assistDoesNothing(at moment: Moment) {
        let stage = RuntimeStage(isGuided: moment == .itsOwnSearch)
        stage.openGrid()
        switch moment {
        case .wholeGrid: break
        case .continuousGrid: stage.tap("B", "A")
        case .itsOwnSearch: stage.tap("A", "Y", "H", "C")
        case .click:
            stage.tap("A", "Y")
            stage.pointer.once(.preparing) { stage.meanwhile(.down("C")) }
            stage.tap("H")
        }
        let frame = stage.frame, searches = stage.guided.searches.count
        stage.tap("C")
        #expect(stage.frame == frame && stage.guided.searches.count == searches)
        #expect(stage.pointer.primitives == (moment == .click ? .click(at: spot) : []))
    }

    // MARK: Off

    @Test("With Guided off, the last letter clicks its spot, and nothing is searched")
    func off() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y", "H")
        #expect(stage.pointer.primitives == .click(at: spot))
        #expect(stage.guided.searches.isEmpty && stage.guided.cellSearches.isEmpty)
        stage.expectAtRest()
    }

    // MARK: Helpers

    /// Guided searches around the spot of A, Y and H.
    private func searchingStage(_ settings: RuntimeSettings = .testing) -> RuntimeStage {
        let stage = RuntimeStage(settings, isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y", "H")
        return stage
    }
}

/// The spot of A, Y and H on the display of 1440 by 900 points.
private let spot = DesktopPoint(x: 1384, y: 21)
/// The middle of the cell of A and Y.
private let middleOfCell = DesktopPoint(x: 1395, y: 28)
