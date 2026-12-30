import Testing
@testable import ArpinoCore

/// Tab asks for the next control. Often none is outlined at that moment: the search still runs, or it has found
/// nothing. The key that acts on the control can follow at once. It must not take the exact spot instead, because the
/// person has asked for a control.
@Suite("Tab while no control is outlined")
struct EarlyTabTests {
    /// What Guided searches.
    enum Place: CaseIterable {
        /// The cell of A and Y. Its small grid is on screen meanwhile.
        case cell
        /// The small cell of A, Y and H.
        case spot
        /// The surroundings of that spot, after C.
        case surroundings

        var letters: [String] { self == .cell ? ["A", "Y"] : ["A", "Y", "H"] }

        /// A stage on which the person has pressed the last letter, or C, and has not let go of it.
        func beginSearch(_ settings: RuntimeSettings = .steady, clicksAreOn: Bool = true) throws -> RuntimeStage {
            let stage = RuntimeStage(settings, clicksAreOn: clicksAreOn, isGuided: true)
            stage.guided.holdCellSearches()
            stage.openGrid()
            for letter in letters.dropLast() { stage.tap(letter) }
            stage.press(letters.last!)
            guard self == .surroundings else { return stage }
            stage.release("H")
            try stage.guided.latest().end(.noCandidate)
            stage.press("C")
            return stage
        }

        var lastKey: String { self == .surroundings ? "C" : letters.last! }
    }

    /// When Tab and the key after it come.
    enum Moment: CaseIterable {
        /// The letter is still down, so without Tab nothing would be searched yet.
        case beforeTheRelease
        case duringTheSearch
        /// The controls are found, and the overlay does not show them yet.
        case beforeTheFrame

        /// Presses the keys at this moment. Then the search finds these controls, or it has found them already. The
        /// overlay shows none of that yet.
        func type(
            _ keys: [String], on stage: RuntimeStage, _ place: Place, find: () throws -> [GuidedTargetProposal]
        ) throws -> [GuidedTargetProposal] {
            func type() { for key in keys { stage.tap(key) } }
            if self == .beforeTheRelease { type() }
            stage.release(place.lastKey)
            if self == .duringTheSearch { type() }
            #expect(stage.pointer.requests.isEmpty && stage.guided.checks.isEmpty)
            stage.holdFrames()
            let controls = try find()
            if self == .beforeTheFrame { type() }
            return controls
        }
    }

    // MARK: The search

    @Test("Tab begins the search at once, and the release of the letter does not begin another one",
          arguments: Place.allCases)
    func search(place: Place) throws {
        let stage = try place.beginSearch()
        stage.tap("Tab")
        let search = try stage.guided.latest(), count = stage.guided.searches.count + stage.guided.cellSearches.count
        #expect(stage.guided.running.map(\.query) == [search.query])
        stage.release(place.lastKey)
        #expect(stage.guided.searches.count + stage.guided.cellSearches.count == count)
        try stage.findThreeClose()
        #expect(stage.frame?.guidance?.choiceNumber == 2 && stage.pointer.requests.isEmpty)
    }

    @Test("Each Tab before the answer goes one control further, and each Shift-Tab one back",
          arguments: Place.allCases, [(1, 2), (2, 3), (4, 2), (-1, 3)])
    func steps(place: Place, _ example: (steps: Int, number: Int)) throws {
        let stage = try place.beginSearch()
        for _ in 0..<abs(example.steps) {
            stage.press("Tab", example.steps < 0 ? [.shift] : [])
            stage.release("Tab")
        }
        try stage.findThreeClose()
        #expect(stage.frame?.guidance?.choiceNumber == example.number)
    }

    // MARK: The key after Tab

    /// What each key does at the control.
    static let clickKeys: [(key: String, button: PointerButton, count: Int)] = [
        ("Space", .primary, 1), ("Z", .primary, 2), ("N", .secondary, 1), ("X", .middle, 1), ("Return", .primary, 1),
    ]

    @Test("A click key waits for the control that Tab has asked for, and clicks it once the overlay shows it",
          arguments: Place.allCases, clickKeys)
    func clickKey(place: Place, _ click: (key: String, button: PointerButton, count: Int)) throws {
        for moment in Moment.allCases {
            let stage = try place.beginSearch()
            let controls = try moment.type(["Tab", click.key], on: stage, place) { try stage.findThreeClose() }
            #expect(stage.frame?.guidance?.choiceNumber == 2 && stage.guided.checks.isEmpty)
            stage.showFrames()
            #expect(stage.guided.checks.map(\.control) == [controls[1]])
            try stage.confirmSuggestion()
            #expect(stage.pointer.primitives == .click(click.button, count: click.count, at: controls[1].target))
            stage.expectAtRest()
        }
    }

    @Test("M and the drag key begin at that control, and an arrow key moves the spot away from it",
          arguments: Place.allCases, ["M", "U", "ArrowRight"])
    func otherKeys(place: Place, key: String) throws {
        let stage = try place.beginSearch()
        stage.tap("Tab", key)
        stage.release(place.lastKey)
        #expect(stage.pointer.requests.isEmpty && stage.frame?.guidance?.state != .proposed)
        let control = try stage.findThreeClose()[1]
        if key == "ArrowRight" {
            #expect(stage.frame?.markedPoint == DesktopPoint(x: control.target.x + 1, y: control.target.y))
            return #expect(stage.pointer.requests.isEmpty)
        }
        for _ in 0..<2 { try stage.confirmSuggestion() }
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.moves.first == control.target && stage.pointer.location == control.target)
        #expect(key == "M" ? stage.frame?.content == .freeMode : stage.frame?.dragPhase == "Holding the item")
    }

    /// Free Mode can also have a shortcut or a tap of its own. All three mean the same.
    enum FreeModeKey: CaseIterable {
        case letter, shortcut, tap

        var settings: RuntimeSettings {
            switch self {
            case .letter: .steady
            case .shortcut: .steady.with(\.shortcuts.freeMode, .press(KeyChord(physicalKey: "F15", modifiers: [])))
            case .tap: .steady.withTaps(free: .oneOptionTap)
            }
        }

        func press(on stage: RuntimeStage) { if self == .letter { stage.tap("M") } else { stage.open(.free) } }
    }

    @Test("Free Mode opens at the control that Tab has asked for, whichever key opens it, and Space clicks there",
          arguments: Place.allCases, FreeModeKey.allCases)
    func freeMode(place: Place, key: FreeModeKey) throws {
        let stage = try place.beginSearch(key.settings)
        stage.tap("Tab")
        key.press(on: stage)
        stage.tap("Space")
        stage.release(place.lastKey)
        #expect(stage.pointer.requests.isEmpty && stage.frame?.content != .freeMode)
        let control = try stage.findThreeClose()[1]
        for _ in 0..<2 { try stage.confirmSuggestion() }
        #expect(stage.frame?.content == .freeMode && stage.pointer.location == control.target)
        #expect(stage.pointer.pressPlaces == [control.target])
    }

    /// The grid keeps I, because it types a character. Free Mode lets it pass.
    @Test("As long as M waits for the control, the app in front gets none of the next keys", arguments: Place.allCases)
    func keyBehindFreeMode(place: Place) throws {
        let stage = try place.beginSearch()
        stage.tap("Tab", "M")
        #expect(stage.press("I") == .consume && stage.release("I") == .consume)
    }

    @Test("With one control, Tab only asks for that one, and it is still the person who clicks it",
          arguments: Place.allCases, Moment.allCases)
    func onlyControl(place: Place, moment: Moment) throws {
        for isFast in [true, false] {
            let stage = try place.beginSearch(), keys = isFast ? ["Tab", "Space"] : ["Tab"]
            _ = try moment.type(keys, on: stage, place) { [try stage.findButton()] }
            stage.showFrames()
            #expect(stage.frame?.guidance?.state == .proposed && stage.pointer.requests.isEmpty)
            #expect(stage.guided.checks.count == (isFast ? 1 : 0))
            if !isFast { stage.tap("Space") }
            try stage.confirmSuggestion()
            #expect(stage.pointer.primitives == .click(at: ManualGuidedSearches.button.point))
            stage.expectAtRest()
        }
    }

    // MARK: No control

    static let answers: [(Place, GuidedTargetQueryOutcome, OverlayGuidanceState)] = Place.allCases.flatMap { place in
        [
            (place, .noCandidate, .nothingInCell), (place, .found([], isComplete: true), .nothingInCell),
            (place, .incomplete, .incomplete), (place, .unavailable, .unavailable),
            (place, .outsideFrontWindow, .outsideFrontWindow),
        ]
    }

    @Test("If there is no control, the keys behind Tab do nothing, and the overlay says why", arguments: answers)
    func nothingIsThere(place: Place, outcome: GuidedTargetQueryOutcome, inTheCell: OverlayGuidanceState) throws {
        // After C, the overlay speaks of the surroundings.
        let state = place == .surroundings && inTheCell == .nothingInCell ? .noCandidate : inTheCell
        for key in Self.clickKeys.map(\.key) + ["M", "U", "ArrowRight"] {
            let stage = try place.beginSearch()
            stage.tap("Tab", key)
            stage.release(place.lastKey)
            try stage.guided.latest().end(outcome)
            stage.settle()
            #expect(stage.frame?.guidance?.state == state && stage.pointer.requests.isEmpty)
            // The person has seen nothing of that yet.
            stage.advance(by: .milliseconds(390))
            stage.tap("Space")
            #expect(stage.frame?.guidance?.state == state && stage.pointer.requests.isEmpty)
            stage.advance(by: .milliseconds(400))
            let spot = try #require(stage.frame?.markedPoint)
            stage.tap("Space")
            #expect(stage.pointer.primitives == .click(at: spot))
        }
    }

    @Test("If there is no control, Free Mode does not open at the exact spot instead, and Space clicks nothing",
          arguments: Place.allCases, FreeModeKey.allCases)
    func freeModeWithoutAControl(place: Place, key: FreeModeKey) throws {
        for comesEarly in [true, false] {
            let stage = try place.beginSearch(key.settings)
            stage.tap("Tab")
            if comesEarly { key.press(on: stage) }
            stage.release(place.lastKey)
            try stage.guided.latest().end(.noCandidate)
            stage.settle()
            let frame = stage.frame, spot = try #require(frame?.markedPoint)
            stage.advance(by: .milliseconds(390))
            if !comesEarly { key.press(on: stage) }
            stage.tap("Space")
            #expect(stage.frame == frame && stage.pointer.requests.isEmpty)
            stage.advance(by: .milliseconds(400))
            key.press(on: stage)
            #expect(stage.frame?.content == .freeMode && stage.pointer.moves == [spot])
        }
    }

    /// The grid of a window opens once that window is found. The person has typed on meanwhile, and here the search of
    /// the cell ends as soon as it begins.
    @Test("The same is true for keys that were typed ahead. Only a key for the control takes the next ones with it",
          arguments: [
        ("A S Tab H", true), ("A S Tab", true), ("A S Tab Space H", false), ("A S Tab M H", false),
        ("A S Tab V Space H", false),
    ])
    func typedAhead(keys: String, goesOn: Bool) throws {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.openGrid()
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        try stage.windows.latest().find()
        stage.settle()
        if !keys.hasSuffix("H") { stage.tap("H") }
        #expect(stage.guided.cellSearches.count == 2 && stage.pointer.requests.isEmpty)
        #expect(stage.guided.searches.count == (goesOn ? 1 : 0))
        #expect(stage.frame?.guidance?.state == (goesOn ? .searching : .nothingInCell))
        #expect(stage.frame?.action == .click(.primary, keys.contains("V") ? .two : .one))
    }

    @Test("If no key has waited for the control, the grid goes on at once", arguments: ["H", "Delete", "C", "V"])
    func gridKeyWithoutAControl(key: String) throws {
        let stage = try Place.cell.beginSearch(), frame = stage.frame
        stage.tap("Tab")
        stage.release("Y")
        try stage.guided.latest().end(.noCandidate)
        #expect(stage.frame?.guidance?.state == .nothingInCell)
        stage.tap(key)
        switch key {
        case "H": #expect(try stage.guided.latest().query.kind == .automatic)
        case "Delete": #expect(stage.frame?.layout == frame?.layout && stage.frame?.guidance == nil)
        case "C": #expect(try stage.guided.latest().query.kind == .manual)
        default: #expect(stage.frame?.action == .click(.primary, .two))
        }
        #expect(stage.pointer.requests.isEmpty)
    }

    /// Nobody sees at once that there is no control. And somebody who types without looking goes on.
    @Test("But a key that acts on a control still means that one for a moment, and after it, no key counts at first",
          arguments: Place.allCases, clickKeys.map(\.key) + ["M", "U", "ArrowRight"])
    func controlKeyWithoutAControl(place: Place, key: String) throws {
        for pause in [Duration.milliseconds(390), .milliseconds(400)] {
            let stage = try place.beginSearch()
            stage.tap("Tab")
            stage.release(place.lastKey)
            try stage.guided.latest().end(.noCandidate)
            let frame = stage.frame, spot = try #require(frame?.markedPoint)
            stage.advance(by: pause)
            stage.tap(key)
            guard pause < .milliseconds(400) else {
                #expect(stage.frame != frame, "the key counts")
                continue
            }
            for next in ["H", "Delete", "C", "Space"] {
                stage.tap(next)
                #expect(stage.frame == frame && stage.pointer.requests.isEmpty)
            }
            stage.advance(by: .milliseconds(400))
            stage.tap("Space")
            #expect(stage.pointer.primitives == .click(at: spot))
        }
    }

    @Test("In a chosen cell, Delete then goes back to its small grid", arguments: [true, false])
    func backToTheCell(isFound: Bool) throws {
        let stage = try Place.cell.beginSearch(), frame = stage.frame
        stage.tap("Tab")
        stage.release("Y")
        if isFound { try stage.findThreeClose() } else { try stage.guided.latest().end(.noCandidate) }
        #expect(stage.frame?.guidance != nil)
        stage.tap("Delete")
        #expect(stage.frame?.layout == frame?.layout && stage.frame?.guidance == nil)
        stage.tap("H")
        #expect(stage.guided.searches.count == 1)
    }

    // MARK: Nothing is searched any more

    /// Why no control is outlined although a square is chosen, and what Tab searches then.
    enum EmptyGrid: CaseIterable {
        /// The search of this part has found nothing.
        case emptyCell, emptySpot, emptySurroundings
        /// A control was found there, but it has changed.
        case changedControl
        /// The person has gone back to the small grid.
        case deletedLetter, deletedSuggestion
        /// The person has moved the spot.
        case movedSpot, movedAwayFromAControl
        /// The same after a search with C.
        case movedAfterC, movedAfterCInTheSmallCell
        /// Guided is off, so nothing was searched.
        case guidedIsOff

        func begin() throws -> RuntimeStage {
            let stage = RuntimeStage(.steady, isGuided: self != .guidedIsOff)
            stage.guided.holdCellSearches()
            stage.openGrid()
            stage.tap("A", "Y")
            let isSpot = [
                .emptySpot, .emptySurroundings, .deletedLetter, .movedAwayFromAControl, .movedAfterCInTheSmallCell,
            ].contains(self)
            if isSpot { stage.tap("H") }
            switch self {
            case .emptyCell, .emptySpot: try stage.guided.latest().end(.noCandidate)
            case .emptySurroundings:
                try stage.guided.latest().end(.noCandidate)
                stage.tap("C")
                try stage.guided.latest().end(.noCandidate)
            case .changedControl:
                try stage.guided.latest().findThree()
                stage.tap("Space")
                stage.guided.checks.last?.end(.hasChanged)
            case .deletedLetter: stage.tap("Delete")
            case .deletedSuggestion:
                try stage.guided.latest().findThree()
                stage.tap("Delete")
            case .movedSpot:
                try stage.guided.latest().end(.noCandidate)
                stage.tap("ArrowRight")
            case .movedAwayFromAControl:
                try stage.findButton()
                stage.tap("ArrowRight")
            case .movedAfterC, .movedAfterCInTheSmallCell:
                try stage.guided.latest().end(.noCandidate)
                stage.tap("C")
                try stage.guided.latest().end(.noCandidate)
                stage.tap("ArrowRight")
            case .guidedIsOff: break
            }
            stage.settle()
            stage.advance(by: .milliseconds(400))
            return stage
        }

        var kind: GuidedTargetQueryKind {
            switch self {
            case .emptySpot, .movedAwayFromAControl, .movedAfterCInTheSmallCell: .automatic
            case .emptySurroundings: .manual
            case .emptyCell, .changedControl, .deletedLetter, .deletedSuggestion, .movedSpot, .movedAfterC,
                 .guidedIsOff: .wholeCell
            }
        }

        var area: DesktopRect {
            switch kind {
            case .wholeCell: DesktopRect(x: 1350, y: 0, width: 90, height: 56.25)
            case .automatic: DesktopRect(x: 1372.5, y: 14.0625, width: 22.5, height: 14.0625)
            case .manual: DesktopRect(x: 1304, y: 0, width: 136, height: 101)
            }
        }

        /// The middle of what is chosen, or where the arrow key has moved the spot.
        var anchor: DesktopPoint {
            switch self {
            case .movedSpot, .movedAfterC: DesktopPoint(x: 1396, y: 28)
            case .movedAwayFromAControl: DesktopPoint(x: 1391, y: 24)
            case .movedAfterCInTheSmallCell: DesktopPoint(x: 1385, y: 21)
            default: kind == .wholeCell ? DesktopPoint(x: 1395, y: 28) : DesktopPoint(x: 1384, y: 21)
            }
        }
    }

    @Test("If nothing is searched any more, Tab searches again and outlines the first control, Shift-Tab the last",
          arguments: EmptyGrid.allCases, [(false, 1), (true, 3)])
    func searchAgain(grid: EmptyGrid, _ way: (isBack: Bool, number: Int)) throws {
        for (key, button, count) in Self.clickKeys {
            let stage = try grid.begin(), modifiers: Set<KeyModifier> = way.isBack ? [.shift] : []
            stage.press("Tab", modifiers)
            stage.release("Tab")
            stage.tap(key)
            let query = try stage.guided.latest().query
            #expect(query.kind == grid.kind && query.area == grid.area && query.anchor == grid.anchor)
            #expect(stage.guided.running.map(\.query) == [query])
            #expect(stage.guided.checks.count == (grid == .changedControl ? 1 : 0) && stage.pointer.requests.isEmpty)
            let controls = try stage.findThreeClose()
            #expect(stage.frame?.guidance?.choiceNumber == way.number)
            #expect(stage.guided.checks.last?.control == controls[way.number - 1])
            try stage.confirmSuggestion()
            #expect(stage.pointer.primitives == .click(button, count: count, at: controls[way.number - 1].target))
            stage.expectAtRest()
        }
    }

    @Test("If there is still no control, the key behind Tab does nothing, and the overlay says why",
          arguments: EmptyGrid.allCases)
    func nothingAgain(grid: EmptyGrid) throws {
        let stage = try grid.begin()
        for _ in 0..<2 {
            stage.tap("Tab", "Space")
            try stage.guided.latest().end(.noCandidate)
            stage.settle()
            #expect(stage.frame?.guidance?.state == (grid.kind == .manual ? .noCandidate : .nothingInCell))
            stage.advance(by: .milliseconds(400))
        }
        #expect(stage.pointer.requests.isEmpty)
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: grid.anchor))
        stage.expectAtRest()
    }

    @Test("A click key right behind the second Tab waits for the second search, as it does after the first one",
          arguments: Place.allCases)
    func secondTab(place: Place) throws {
        let stage = try place.beginSearch()
        stage.tap("Tab")
        stage.release(place.lastKey)
        try stage.guided.latest().end(.noCandidate)
        stage.tap("Tab", "Space")
        #expect(stage.pointer.requests.isEmpty)
        let controls = try stage.findThreeClose()
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: controls[0].target))
        stage.expectAtRest()
    }

    @Test("While Guided is off, the release of the last letter clicks its spot, also after Tab")
    func tabDuringTheLastLetter() {
        let stage = RuntimeStage(.steady)
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.tap("Tab")
        #expect(stage.guided.searches.isEmpty && stage.guided.cellSearches.isEmpty)
        stage.release("H")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 1384, y: 21)))
        stage.expectAtRest()
    }

    @Test("Before a square is chosen, and in Continuous Grid, Tab searches nothing", arguments: [
        ("", DesktopPoint(x: 720, y: 450)), ("A", DesktopPoint(x: 720, y: 28)),
        ("B A Y", DesktopPoint(x: 1395, y: 28)),
        ("A C ArrowRight", DesktopPoint(x: 721, y: 28)), ("ArrowUp C ArrowRight", DesktopPoint(x: 721, y: 449)),
    ], [true, false])
    func noSquare(_ example: (keys: String, middle: DesktopPoint), isGuided: Bool) {
        let stage = RuntimeStage(.steady, isGuided: isGuided)
        stage.openGrid()
        for key in example.keys.split(separator: " ") { stage.tap(String(key)) }
        let frame = stage.frame, searches = stage.guided.searches.count
        stage.tap("Tab")
        #expect(stage.frame == frame && stage.guided.searches.count == searches && stage.guided.cellSearches.isEmpty)
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: example.middle))
    }

    // MARK: Keys that count at once

    @Test("A key that asks for something else does not wait for the control", arguments: [
        (Place.cell, "H"), (.cell, "Delete"), (.cell, "C"), (.cell, "Escape"), (.spot, "Delete"), (.spot, "C"),
        (.spot, "Escape"), (.surroundings, "Delete"), (.surroundings, "Escape"),
    ])
    func otherWish(place: Place, key: String) throws {
        let stage = try place.beginSearch(), other = try place.beginSearch()
        for stage in [stage, other] { stage.release(place.lastKey) }
        let search = try stage.guided.latest()
        stage.tap("Tab", key)
        other.tap(key)
        #expect(stage.frame == other.frame && stage.guided.endedAttempts.contains(search.query.attempt))
        search.findThree()
        stage.settle()
        #expect(stage.frame == other.frame && stage.pointer.requests.isEmpty)
    }

    @Test("The shortcut of another mode does not wait for the control either, and it also works if there is none",
          arguments: Place.allCases, [true, false])
    func otherMode(place: Place, searchHasEnded: Bool) throws {
        let stage = try place.beginSearch()
        stage.tap("Tab")
        if searchHasEnded {
            stage.release(place.lastKey)
            try stage.guided.latest().end(.noCandidate)
        }
        try stage.beginQuickMode().find(.named)
        stage.settle()
        #expect(stage.labels == ["A", "S", "D"] && stage.guided.running.isEmpty)
    }

    /// Continuous Grid belongs to a display.
    @Test("In the grid of a window, B does nothing, also not to the search that Tab has begun")
    func continuousGridInAWindow() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        try stage.openWindowGrid()
        stage.tap("A", "S")
        let search = try stage.guided.latest(), middle = search.query.anchor
        stage.tap("Tab", "B", "Space")
        #expect(stage.pointer.requests.isEmpty)
        let place = DesktopPoint(x: middle.x + 4, y: middle.y)
        search.find(DesktopRect(x: middle.x, y: middle.y - 4, width: 8, height: 8), at: place)
        stage.settle()
        try stage.confirmSuggestion()
        #expect(stage.pointer.pressPlaces == [place])
    }

    /// The arrow key went down before Tab, so it has moved the spot already.
    @Test("The release of an arrow key means nothing to the control, also if all of it was typed ahead")
    func releaseOfAnArrowKey() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "S")
        stage.press("ArrowRight")
        stage.tap("Tab")
        stage.release("ArrowRight")
        stage.tap("H")
        try stage.windows.latest().find()
        stage.settle()
        #expect(stage.guided.searches.count == 1 && stage.frame?.guidance?.state == .searching)
    }

    @Test("The keys that change the action count at once, and the search goes on", arguments: Place.allCases)
    func action(place: Place) throws {
        let stage = try place.beginSearch()
        stage.tap("Tab", "PageDown", "V")
        stage.release(place.lastKey)
        #expect(stage.frame?.action == .click(.secondary, .two))
        let control = try stage.findThreeClose()[1]
        stage.tap("Return")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(.secondary, count: 2, at: control.target))
    }

    @Test("Escape takes back the key that waits", arguments: Place.allCases)
    func escape(place: Place) throws {
        let stage = try place.beginSearch()
        stage.tap("Tab", "Space", "Escape")
        #expect(stage.frame == nil)
        stage.release(place.lastKey)
        try stage.findThreeClose()
        #expect(stage.pointer.requests.isEmpty)
        stage.expectAtRest()
    }

    @Test("While clicks are off, the overlay only shows the control", arguments: Place.allCases)
    func clicksOff(place: Place) throws {
        let stage = try place.beginSearch(clicksAreOn: false)
        stage.tap("Tab", "Space")
        stage.release(place.lastKey)
        try stage.findThreeClose()
        #expect(stage.frame?.guidance?.choiceNumber == 2 && stage.guided.checks.isEmpty)
    }
}

private extension RuntimeStage {
    /// Guided's newest search ends with three buttons. All of them are in the small cell of A, Y and H.
    @discardableResult
    func findThreeClose() throws -> [GuidedTargetProposal] {
        defer { settle() }
        return try guided.latest().findThree(from: 1_376, apart: 8)
    }
}
