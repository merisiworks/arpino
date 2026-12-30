import Testing
@testable import ArpinoCore

@Suite("Opening and leaving Free Mode")
struct FreeModeOpeningTests {
    // MARK: From the grid

    @Test("M opens Free Mode from the grid and shows where the pointer is")
    func fromGrid() {
        let stage = RuntimeStage()
        stage.pointer.location = DesktopPoint(x: 720, y: 450)
        stage.openGrid()
        stage.tap("M")
        #expect(stage.frame?.content == .freeMode)
        #expect(stage.frame?.freeMode?.origin == NormalizedGridPoint(x: 0.5, y: 0.5))
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("If something is chosen, the pointer first goes where a click key would click", arguments: [
        (["A"], DesktopPoint(x: 720, y: 28)), (["A", "Y"], DesktopPoint(x: 1395, y: 28)),
        (["ArrowRight"], DesktopPoint(x: 721, y: 450)), (["A", "Y", "ArrowLeft"], DesktopPoint(x: 1394, y: 28)),
    ] as [([String], DesktopPoint)])
    func chosenPlace(keys: [String], place: DesktopPoint) {
        let stage = RuntimeStage()
        stage.openGrid()
        for key in keys { stage.tap(key) }
        stage.tap("M")
        #expect(stage.frame?.content == .freeMode && stage.pointer.primitives == [.move(to: place)])
        #expect(stage.frame?.freeMode?.origin == stage.frame?.geometry.gridPoint(at: place))
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: place) && stage.frame?.content == .freeMode)
    }

    @Test("A pointer on another display than the grid, or nowhere, goes to the middle of the grid", arguments: [
        DesktopPoint(x: 1_500, y: 100), DesktopPoint(x: -1, y: -1), nil,
    ])
    func pointerIsElsewhere(pointer: DesktopPoint?) throws {
        let stage = RuntimeStage(displays: .twoDisplays), windowStage = RuntimeStage(displays: .twoDisplays)
        stage.openGrid()
        // This window has 720 by 450 points and begins at 100 and 100.
        try windowStage.openWindowGrid()
        for (stage, middle) in [(stage, DesktopPoint(x: 720, y: 450)), (windowStage, DesktopPoint(x: 460, y: 325))] {
            stage.pointer.location = pointer
            stage.tap("M")
            #expect(stage.frame?.geometry.display.id == 1 && stage.frame?.geometry.scope == .display)
            #expect(stage.pointer.primitives == [.move(to: middle)])
        }
    }

    @Test("Free Mode opens on the display of the grid. While clicks are off, it opens where the pointer is",
          arguments: [true, false])
    func displayOfTheGrid(clicksAreOn: Bool) throws {
        let stage = RuntimeStage(displays: .twoDisplays, clicksAreOn: clicksAreOn)
        stage.openGrid()
        stage.tap("RightBracket", "M")
        #expect(stage.frame?.content == .freeMode && stage.frame?.geometry.display.id == (clicksAreOn ? 2 : 1))
        #expect(stage.pointer.primitives == (clicksAreOn ? [.move(to: DesktopPoint(x: 2_160, y: 450))] : []))
        let geometry = try #require(stage.frame?.geometry), pointer = try #require(stage.pointer.location)
        #expect(stage.frame?.freeMode?.origin == geometry.gridPoint(at: pointer))
    }

    @Test("From Quick Mode, the pointer goes to the chosen control, or stays where it is if nothing is typed",
          arguments: [true, false], [true, false])
    func fromQuickMode(isChosen: Bool, withALetter: Bool) throws {
        let stage = RuntimeStage(.testing.withTaps(free: .oneControlTap))
        // The first button has the label A and 70 by 36 points, and it begins at 150 and 180.
        try stage.openQuickMode()
        if isChosen { stage.tap("A") }
        if withALetter { stage.tap("M") } else { stage.open(.free) }
        if isChosen { try stage.confirmControl() }
        #expect(stage.frame?.content == .freeMode)
        #expect(stage.pointer.primitives == (isChosen ? [.move(to: DesktopPoint(x: 185, y: 198))] : []))
    }

    /// The labels of the last two buttons are YA and YS. Two slashes begin the search for an exact name.
    @Test("What is typed must choose a control. Otherwise Free Mode does not open, and the next keys do nothing",
          arguments: [
        ("Y", true), ("Y", false), ("Y D", true), ("Y D", false), ("Slash", false), ("Slash S", false),
        ("Slash Slash S A", false),
    ])
    func unfinishedChoice(typed: String, withALetter: Bool) throws {
        let stage = RuntimeStage(.testing.withTaps(free: .oneControlTap))
        try stage.openQuickMode(.init(count: 17, names: ["Save", "Send", "Save As…"]))
        for key in typed.split(separator: " ") { stage.tap(String(key)) }
        let status = stage.quickStatus, labels = stage.labels
        for _ in 1...2 {
            if withALetter { stage.tap("M") } else { stage.open(.free) }
            stage.tap("Space", "D", "Return")
            // A slash behind the text of a search means nothing, so it does not end the pause either.
            if typed.hasPrefix("Slash S") { stage.tap("Slash", "D") }
            #expect(stage.quickStatus == status && stage.labels == labels && stage.pointer.requests.isEmpty)
        }
        // After a pause, every key counts again.
        stage.advance(by: .milliseconds(400))
        for _ in typed.split(separator: " ") { stage.tap("Delete") }
        if typed.hasPrefix("Slash") { stage.tap("Delete") }
        stage.tap("M")
        #expect(stage.frame?.content == .freeMode)
    }

    /// What Quick Mode shows when it has no labels.
    enum WithoutLabels: CaseIterable { case loading, openedAgain, areas, nothingFound, changedControl }

    @Test("M opens Free Mode also while Quick Mode shows no labels", arguments: WithoutLabels.allCases)
    func withoutLabels(state: WithoutLabels) throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        switch state {
        // Only a letter can be a label that comes too early.
        case .loading: stage.tap("Delete")
        case .openedAgain:
            // This letter was meant for the labels of before.
            stage.tap("S")
            stage.open(.quick)
        case .areas: stage.tap("Tab")
        case .nothingFound: search.end(.empty)
        case .changedControl:
            try search.find()
            stage.tap("A", "Space")
            stage.controls.checks.last?.end(.hasChanged)
            stage.advance(by: .milliseconds(400))
        }
        #expect(stage.labels.isEmpty == (state != .areas))
        stage.tap("M")
        #expect(stage.frame?.content == .freeMode && stage.pointer.events.isEmpty)
        // The search is over, and an answer that comes later shows nothing.
        #expect(stage.controls.endedSessions.contains(search.session))
        try search.find()
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("An M that is typed while the front window is searched opens Free Mode when the window is found")
    func duringTheSearch() throws {
        let stage = RuntimeStage()
        stage.press("Space", [.control, .shift, .command])
        stage.release("Space")
        stage.tap("M")
        #expect(stage.frame == nil)
        // Free Mode is certain to follow, and it keeps R, but not I.
        #expect(stage.press("I") == .passThrough && stage.release("I") == .passThrough)
        stage.tap("R")
        try stage.windows.latest().find()
        stage.settle()
        #expect(stage.frame?.content == .freeMode && stage.pointer.primitives == .click(.secondary))
    }

    @Test("M ends the search of Guided, and an answer that comes later suggests nothing", arguments: [
        ["A", "Y"], ["A", "Y", "H"],
    ])
    func guidedSearch(chosen: [String]) throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        for key in chosen { stage.tap(key) }
        let search = try #require(stage.guided.searches.last ?? stage.guided.cellSearches.last)
        stage.tap("M")
        #expect(stage.guided.endedAttempts.last == search.query.attempt)
        search.find(DesktopRect(x: 1380, y: 14, width: 20, height: 20), at: DesktopPoint(x: 1390, y: 24))
        stage.settle()
        #expect(stage.frame?.content == .freeMode && stage.frame?.guidance == nil)
    }

    @Test("From a control that Guided suggests, Free Mode opens at that control")
    func guidedSuggestion() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y", "H")
        try stage.findButton()
        stage.tap("M")
        #expect(stage.frame?.guidance?.state == .proposed && stage.pointer.events.isEmpty)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == [.move(to: ManualGuidedSearches.button.point)])
        #expect(stage.frame?.content == .freeMode && stage.frame?.guidance == nil)
    }

    @Test("If the key of a cell is still down when Free Mode opens, its release begins no search")
    func guidedCell() {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A")
        stage.press("Y")
        stage.tap("M")
        stage.release("Y")
        #expect(stage.guided.cellSearches.isEmpty && stage.frame?.content == .freeMode)
    }

    @Test("In Continuous Grid, an M during a click opens Free Mode after it, and the next keys count there",
          arguments: 0..<3)
    func duringAClick(event: Int) {
        let stage = RuntimeStage(.steady)
        stage.openGrid()
        stage.tap("B")
        stage.pointer.once(.preparing, ofEvent: event) {
            stage.typeMeanwhile("M")
            stage.meanwhile(.down("D"))
        }
        stage.tap("A", "Y", "H")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 1384, y: 21)))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.last == DesktopPoint(x: 1390, y: 21))
    }

    @Test("If Guided is just moving the pointer to a control, M takes that over, so the pointer goes there once")
    func duringGuidedMove() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        stage.tap("A", "Y")
        try stage.findButton()
        stage.tap("M")
        // The app is just asked for the move of Guided. After that, it is asked for the one of M.
        for _ in 0..<2 {
            #expect(stage.pointer.events.isEmpty)
            try stage.confirmSuggestion()
        }
        #expect(stage.pointer.primitives == [.move(to: ManualGuidedSearches.button.point)])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("The overlay names the keys that press the buttons, as they are in the settings")
    func buttonKeyHint() throws {
        let stage = RuntimeStage(try .testing(["freeMode.keys.rightButton": "T"]))
        stage.openFreeMode()
        #expect(try #require(stage.frame?.freeMode?.keyHint).contains("Space T E Q F for the buttons"))
    }

    @Test("The overlay names the key that clicks and closes Free Mode, but only if there is one")
    func hint() throws {
        func hint(_ settings: RuntimeSettings = .testing, clicksAreOn: Bool = true) throws -> String {
            let stage = RuntimeStage(settings, clicksAreOn: clicksAreOn)
            stage.openFreeMode()
            return try #require(stage.frame?.freeMode?.keyHint)
        }
        #expect(try hint().contains("Return to click and close"))
        #expect(try !hint(clicksAreOn: false).contains("to click and close"))
        // Now Return is a button key like the others, and Free Mode stays open after its click.
        let returnIsPrimaryButton = try RuntimeSettings.testing(["freeMode.keys.leftButton": "Return"])
        #expect(try !hint(returnIsPrimaryButton).contains("to click and close"))
    }

    // MARK: The shortcut

    private static let withShortcut = try! RuntimeSettings.testing(["shortcuts.freeMode": "control+shift+M"])

    @Test("With its shortcut, Free Mode opens without a grid before it")
    func shortcut() {
        let stage = RuntimeStage(Self.withShortcut)
        #expect(stage.pressShortcut() == .consume)
        #expect(stage.send(.repeated("M", [.control, .shift])) == .consume)
        #expect(stage.release("M") == .consume)
        #expect(stage.screen.frames.map(\.content) == [.freeMode])
        #expect(stage.pointer.requests.isEmpty, "M is also a scroll key, but not yet")
        stage.tap("G")
        #expect(stage.frame?.content == .grid(.fullGrid))
        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("Without a shortcut for Free Mode in the settings, the front app gets those keys")
    func noShortcut() {
        let stage = RuntimeStage()
        #expect(stage.pressShortcut() == .passThrough && stage.release("M") == .passThrough)
        #expect(stage.screen.events.isEmpty)
    }

    @Test("A repeat of the shortcut opens nothing")
    func repeatedShortcut() {
        let stage = RuntimeStage(Self.withShortcut)
        #expect(stage.send(.repeated("M", [.control, .shift])) == .passThrough)
        stage.expectAtRest()
    }

    // MARK: New settings

    @Test("New settings wait until Free Mode is closed, and the next one has them")
    func newSettings() throws {
        let stage = RuntimeStage(.steady)
        let next = stage.environment.with(\.configurationGeneration, 8)
            .with(\.settings, try .testing(["freeMode.easeInMilliseconds": 0, "freeMode.speed": 1_200]))
        stage.openFreeMode()
        #expect(!stage.runtime.adoptEnvironmentIfIdle(next))
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        stage.release("D")
        stage.tap("Escape")
        #expect(stage.runtime.adoptEnvironmentIfIdle(next))
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.map(\.x) == [106, 118])
    }
}

private extension RuntimeStage {
    /// Control, Shift and M.
    func pressShortcut() -> KeyRouting { press("M", [.control, .shift]) }
}
