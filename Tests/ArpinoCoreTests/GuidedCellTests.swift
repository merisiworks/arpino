import Testing
@testable import ArpinoCore

/// Guided also looks into a cell as soon as it is chosen. The small grid is on screen meanwhile, so nobody has to wait,
/// and the same three letters always choose the same spot.
@Suite("Guided in a chosen cell")
struct GuidedCellTests {
    private let button = ManualGuidedSearches.button.point

    // MARK: The search

    @Test("The release of the second letter starts a search of the whole cell. The small grid is there already")
    func search() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        stage.tap("A")
        stage.press("Y")
        let frame = stage.frame
        #expect(frame?.stage == .cellSelected && stage.guided.cellSearches.isEmpty)
        stage.release("Y")
        let query = try stage.guided.latest().query, cell = DesktopRect(x: 1350, y: 0, width: 90, height: 56.25)
        #expect(query.kind == .wholeCell && query.area == cell && query.anchor == DesktopPoint(x: 1395, y: 28))
        #expect(stage.frame == frame && stage.guided.cellSearches.count == 1)
    }

    @Test("The letter may come up in any order, but the pointer goes there by itself only without any other key",
          arguments: [
        ([.down("A"), .down("Y"), .up("A"), .up("Y")], true), ([.down("A"), .down("Y"), .up("Y"), .up("A")], false),
        ([.down("A"), .up("A"), .down("Y"), .down("Tab"), .up("Tab"), .up("Y")], false),
    ] as [([KeyEvent], Bool)])
    func overlappingKeys(events: [KeyEvent], movesThere: Bool) throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        for event in events { stage.send(event) }
        #expect(stage.guided.cellSearches.count == 1 && stage.frame?.stage == .cellSelected)
        try stage.findButton()
        #expect(stage.frame?.guidance?.state == .proposed && stage.guided.checks.count == (movesThere ? 1 : 0))
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("After C, only its own search around the middle counts, even if the letter of the cell comes up later")
    func searchKeyBeforeTheRelease() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        stage.tap("A")
        stage.press("Y")
        stage.tap("C")
        stage.release("Y")
        #expect(stage.guided.cellSearches.isEmpty && stage.guided.searches.count == 1)
        #expect(try stage.guided.latest().query.kind == .manual)
    }

    @Test("Every cell of a window's grid is searched too, even if its edges are no round numbers")
    func windowGrid() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        // On this display of 1440 by 900 points, the grid of this window has 13 columns and 11 rows.
        try stage.openWindowGrid(in: ManualWindow(frame: DesktopRect(x: 101, y: 100, width: 1_171, height: 613)))
        let keys = GridKeyMatrix.defaults.keys
        for row in keys.prefix(11) {
            stage.tap(row)
            for column in keys.prefix(13) { stage.tap(column, "Delete") }
            stage.tap("Delete")
        }
        #expect(stage.guided.cellSearches.count == 11 * 13)
    }

    @Test("In Continuous Grid, no cell is searched")
    func continuousGrid() {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("B", "A", "Y")
        #expect(stage.frame?.stage == .cellSelected && stage.guided.cellSearches.isEmpty)
    }

    /// Answers without a control that the pointer may go to.
    enum Unclear: CaseIterable { case nothing, incomplete, unavailable, outside }

    @Test("Without a clear answer, the small grid goes on as if nothing had happened", arguments: Unclear.allCases)
    func unclear(answer: Unclear) throws {
        let stage = searchingStage(), search = try stage.guided.latest(), frame = stage.frame
        switch answer {
        case .nothing: search.end(.noCandidate)
        case .incomplete: search.end(.incomplete)
        case .unavailable: search.end(.unavailable)
        case .outside: search.find(DesktopRect(x: 1330, y: 14, width: 60, height: 20), at: DesktopPoint(x: 1340, y: 24))
        }
        stage.settle()
        #expect(stage.frame == frame && stage.guided.checks.isEmpty)
        #expect(stage.guided.endedAttempts.contains(search.query.attempt))
        stage.tap("H")
        #expect(stage.guided.searches.count == 1)
    }

    // MARK: One control

    @Test("The pointer goes to the only control, after the overlay shows it and the app has confirmed it")
    func onlyControl() throws {
        let stage = searchingStage()
        stage.holdFrames()
        try stage.findButton()
        #expect(stage.frame?.guidance?.state == .proposed && stage.guided.checks.isEmpty)
        stage.showFrames()
        #expect(stage.guided.checks.count == 1 && stage.pointer.events.isEmpty)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == [.move(to: button)] && stage.guided.looks.moments == [.beforeTheMove])
        #expect(stage.frame?.guidance?.state == .proposed)

        // It goes there only once. A click key clicks, after another check.
        stage.tap("Space")
        #expect(stage.guided.checks.count == 2)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == [.move(to: button)] + .click(at: button))
        stage.expectAtRest()
    }

    @Test("If there can be more controls in the cell, the pointer stays, and the one that was found is outlined")
    func perhapsNotTheOnlyOne() throws {
        let stage = searchingStage()
        try stage.guided.latest().findButton(isComplete: false)
        #expect(stage.frame?.guidance?.state == .proposed && stage.guided.checks.isEmpty)
        stage.tap("Space")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
    }

    @Test("If the pointer shall not go there by itself, the control is only outlined, and a click key clicks it")
    func automaticMoveOff() throws {
        let stage = RuntimeStage(try .testing(["controls.moveToOnlyControl": false]), isGuided: true)
        chooseCell(on: stage)
        try stage.findButton()
        #expect(stage.frame?.guidance?.state == .proposed && stage.guided.checks.isEmpty)
        stage.tap("Space")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
        stage.expectAtRest()
    }

    @Test("While clicks are off, the pointer stays where it is")
    func clicksOff() throws {
        let stage = RuntimeStage(clicksAreOn: false, isGuided: true)
        chooseCell(on: stage)
        try stage.findButton()
        #expect(stage.frame?.guidance?.state == .proposed)
        stage.tap("Space")
        #expect(stage.guided.checks.isEmpty && stage.pointer.requests.isEmpty)
    }

    /// The person has asked for the click, but not for the movement before it.
    @Test("If the control has changed, the small grid comes back. After a click key, its status says why",
          arguments: [true, false], [TargetChecks.Answer.hasChanged, .unknown])
    func changedControl(pointerIsThere: Bool, answer: TargetChecks.Answer) throws {
        let stage = searchingStage(), frame = stage.frame
        try stage.findButton()
        if pointerIsThere {
            try stage.confirmSuggestion()
            stage.tap("Space")
        }
        stage.guided.checks.last?.end(answer)
        stage.settle()
        #expect(stage.frame?.layout == frame?.layout && stage.frame?.guidance == nil)
        #expect(stage.pointer.primitives == (pointerIsThere ? [.move(to: button)] : []))
        let reason = answer == .hasChanged ? "Target changed or covered" : "The app answered too slowly"
        #expect(stage.frame?.visibleStatusText == (pointerIsThere ? "\(reason) · " : "") + "Choose a small cell")
        #expect(stage.announcements.last?.contains(reason) == pointerIsThere)
        stage.tap("H")
        // After a click that was refused, the next keys can still be meant for what comes after it.
        #expect(stage.guided.searches.count == (pointerIsThere ? 0 : 1))
        stage.advance(by: .milliseconds(400))
        stage.tap("H")
        #expect(stage.guided.searches.count == 1)
        stage.tap("Delete")
        #expect(stage.frame?.visibleStatusText == "Choose a small cell")
    }

    /// Tab goes to the app, which gives the keyboard to its password field. So macOS hides the release of Tab.
    @Test("After a login with the keyboard, the pointer still goes to the only control by itself")
    func afterALogin() throws {
        let stage = RuntimeStage(isGuided: true)
        stage.press("Tab")
        stage.secureTypingIsOn.value = true
        stage.hideRelease(of: "Tab")
        stage.secureTypingIsOn.value = false
        chooseCell(on: stage)
        try stage.findButton()
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == [.move(to: button)])
    }

    @Test("If a click key goes down before the pointer moves there, the pointer waits for its release and then clicks",
          arguments: ["Space", "Return"])
    func earlyPress(key: String) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.press(key)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives.isEmpty && stage.guided.checks.count == 1)
        stage.release(key)
        #expect(stage.guided.checks.count == 2)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
        stage.expectAtRest()
    }

    @Test("If it goes down while the pointer moves there, its release clicks all the same",
          arguments: ["Space", "Return"])
    func pressDuringTheMove(key: String) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.pointer.once(.checked) { stage.meanwhile(.down(key)) }
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == [.move(to: button)] && stage.guided.checks.count == 1)
        stage.release(key)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == [.move(to: button)] + .click(at: button))
        stage.expectAtRest()
    }

    @Test("If a click key comes while the app is asked for that move, the app is asked anew. Only that answer counts",
          arguments: ["Space", "Return"], [true, false])
    func clickDuringTheCheck(key: String, wasThere: Bool) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.tap(key)
        #expect(stage.guided.checks.count == 1)
        if wasThere { stage.guided.checks[0].confirm() } else { stage.guided.checks[0].end(.hasChanged) }
        stage.settle()
        #expect(stage.guided.checks.count == 2 && stage.pointer.events.isEmpty)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
        stage.expectAtRest()
    }

    /// The person has not asked for this move.
    @Test("If the control goes away right before the pointer moves, the pointer stays, and the small grid goes on")
    func controlIsGone() throws {
        let stage = searchingStage(), frame = stage.frame
        try stage.findButton()
        try stage.confirmSuggestion(isStillThere: { false })
        #expect(stage.frame?.layout == frame?.layout && stage.frame?.guidance == nil && stage.status == .modeOpen)
        #expect(stage.pointer.requests.isEmpty)
        stage.tap("H")
        #expect(stage.guided.searches.count == 1)
    }

    /// The control is not where it was, and perhaps another one is there.
    @Test("If the person scrolls before that move, the pointer stays too, and the small grid goes on")
    func scrolledPage() throws {
        let stage = searchingStage(), frame = stage.frame
        try stage.findButton()
        stage.runtime.pageScrolled()
        try stage.confirmSuggestion()
        #expect(stage.frame?.layout == frame?.layout && stage.frame?.guidance == nil && stage.status == .modeOpen)
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("If macOS does not move the pointer, the grid closes, and a note says why. A click key does not hide that",
          arguments: [nil, "Space", "Return"])
    func failedMove(key: String?) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.pointer.decide { _ in .isUnconfirmed(arrived: false) }
        if let key { stage.pointer.once(.posted) { stage.typeMeanwhile(key) } }
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives.isEmpty && stage.status == .modeClosed(.pointerDidNotMove))
        stage.expectAtRest()
    }

    /// When the person chooses another action.
    enum ActionMoment { case beforeTheLetters, beforeTheRelease, duringTheSearch, duringTheCheck, pointerIsThere }

    @Test("Page Up, Page Down and V change what Return does at the control, whenever they come. Guided goes on",
          arguments: [
        (.beforeTheLetters, true), (.beforeTheRelease, true), (.pointerIsThere, true),
        // Like any other key, they keep the pointer from going there by itself.
        (.duringTheSearch, false), (.duringTheCheck, false),
    ] as [(ActionMoment, Bool)])
    func otherAction(at moment: ActionMoment, pointerMovesThere: Bool) throws {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        if moment == .beforeTheLetters { stage.tap("PageDown", "V") }
        stage.tap("A")
        stage.press("Y")
        if moment == .beforeTheRelease { stage.tap("PageDown", "V") }
        stage.release("Y")
        if moment == .duringTheSearch { stage.tap("PageDown", "V") }
        try stage.findButton()
        if moment == .duringTheCheck { stage.tap("PageDown", "V") }
        if moment != .duringTheSearch { try stage.confirmSuggestion() }
        if moment == .pointerIsThere { stage.tap("PageDown", "V") }
        #expect(stage.frame?.guidance?.state == .proposed && stage.frame?.action == .click(.secondary, .two))
        #expect(stage.pointer.primitives == (pointerMovesThere ? [.move(to: button)] : []))
        stage.tap("Return")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == (pointerMovesThere ? [.move(to: button)] : [])
            + .click(.secondary, count: 2, at: button))
        stage.expectAtRest()
    }

    // MARK: Several controls

    @Test("Of several controls, Tab and Shift-Tab choose one. The pointer stays until a click key clicks it")
    func severalControls() throws {
        let stage = searchingStage(), controls = try findThreeControls(on: stage)
        #expect(stage.frame?.guidance?.choiceNumber == 1 && stage.frame?.guidance?.choiceCount == 3)
        for (modifiers, number) in [([], 2), ([], 3), ([], 1), ([.shift], 3)] as [(Set<KeyModifier>, Int)] {
            stage.press("Tab", modifiers)
            stage.release("Tab", modifiers)
            #expect(stage.frame?.guidance?.choiceNumber == number)
        }
        #expect(stage.guided.checks.isEmpty && stage.pointer.requests.isEmpty)
        stage.tap("Space")
        #expect(stage.guided.checks.map(\.control) == [controls[2]])
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: controls[2].target))
        stage.expectAtRest()
    }

    @Test("While clicks are off, Tab still goes from one to the next")
    func severalControlsWithClicksOff() throws {
        let stage = RuntimeStage(clicksAreOn: false, isGuided: true)
        chooseCell(on: stage)
        try findThreeControls(on: stage)
        stage.tap("Tab", "Space")
        #expect(stage.frame?.guidance?.choiceNumber == 2 && stage.guided.checks.isEmpty)
    }

    @Test("Another action does not change which one is chosen")
    func otherActionForOneOfSeveral() throws {
        let stage = searchingStage(), controls = try findThreeControls(on: stage)
        stage.tap("Tab", "PageDown")
        #expect(stage.frame?.guidance?.choiceNumber == 2)
        stage.tap("Return")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(.secondary, at: controls[1].target))
        stage.expectAtRest()
    }

    @Test("Tab also counts before the controls are found", arguments: [(1, 2), (2, 3), (4, 2), (-1, 3)])
    func tabDuringTheSearch(steps: Int, number: Int) throws {
        let stage = searchingStage(), frame = stage.frame
        let modifiers: Set<KeyModifier> = steps < 0 ? [.shift] : []
        for _ in 0..<abs(steps) {
            stage.press("Tab", modifiers)
            stage.release("Tab", modifiers)
        }
        #expect(stage.frame == frame)
        try findThreeControls(on: stage)
        #expect(stage.frame?.guidance?.choiceNumber == number)
    }

    @Test("A click key after Tab clicks the control that Tab has reached, as soon as the overlay shows it")
    func clickKeyRightAfterTab() throws {
        let stage = searchingStage(), controls = try findThreeControls(on: stage)
        stage.holdFrames()
        stage.tap("Tab", "Tab", "Space")
        #expect(stage.frame?.guidance?.choiceNumber == 3 && stage.pointer.requests.isEmpty)
        stage.showFrames()
        #expect(stage.guided.checks.map(\.control) == [controls[2]])
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: controls[2].target))
        stage.expectAtRest()
    }

    @Test("While a click key is down, Tab does nothing")
    func tabDuringTheClickKey() throws {
        let stage = searchingStage(), controls = try findThreeControls(on: stage)
        stage.press("Space")
        stage.tap("Tab")
        stage.release("Space")
        #expect(stage.frame?.guidance?.choiceNumber == 1)
        #expect(stage.guided.checks.map(\.control) == [controls[0]])
    }

    // MARK: The next key

    /// Where Guided is when the third letter goes down.
    enum Moment: CaseIterable {
        case searching, foundTooLateForTheOverlay, checkedForTheMove, pointerIsThere, several
    }

    @Test("The third letter always chooses its own spot, whatever Guided has found", arguments: Moment.allCases)
    func thirdLetter(at moment: Moment) throws {
        let stage = searchingStage(), search = try stage.guided.latest()
        switch moment {
        case .searching: break
        case .foundTooLateForTheOverlay:
            stage.holdFrames()
            search.findButton()
        case .checkedForTheMove: try stage.findButton()
        case .pointerIsThere:
            try stage.findButton()
            try stage.confirmSuggestion()
        case .several: try findThreeControls(on: stage)
        }
        switch moment {
        case .checkedForTheMove, .pointerIsThere, .several:
            let frame = try #require(stage.frame)
            #expect(frame.showsFaintSubgrid)
            #expect(frame.visiblePart != nil && frame.visiblePart == frame.subgridRegion)
        case .searching, .foundTooLateForTheOverlay: break
        }
        let events = stage.pointer.events
        stage.press("J")
        #expect(stage.guided.endedAttempts.contains(search.query.attempt))
        // Whatever is answered now comes too late.
        search.findButton()
        stage.guided.checks.last?.confirm()
        stage.showFrames()
        stage.release("J")
        #expect(stage.guided.searches.map(\.query.anchor) == [DesktopPoint(x: 1406, y: 21)])
        #expect(stage.frame?.guidance?.state == .searching && stage.pointer.events == events)
        #expect(stage.frame?.visiblePart == nil)
    }

    @Test("Once a click key has accepted a control, its click comes first, whatever the next key is",
          arguments: ["J", "Space", "Tab", "C", "V", "B", "U"], ["Space", "Return"])
    func keyAfterTheClickKey(key: String, clickKey: String) throws {
        let stage = searchingStage(), controls = try findThreeControls(on: stage)
        stage.tap(clickKey)
        let frame = stage.frame
        #expect(stage.press(key) == .consume)
        #expect(stage.release(key) == .consume)
        #expect(stage.frame == frame && stage.guided.checks.count == 1)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: controls[0].target))
        stage.expectAtRest()
    }

    @Test("A key that asks for something else ends the search of the cell. An answer that comes later changes nothing",
          arguments: ["H", "Delete", "C", "M", "Space", "Return", "Z", "B", "Escape"])
    func laterKey(key: String) throws {
        let stage = searchingStage(), search = try stage.guided.latest()
        stage.tap(key)
        search.findButton()
        stage.settle()
        // Everything is as if there had been no answer at all.
        let other = searchingStage()
        other.tap(key)
        #expect(stage.frame == other.frame && stage.pointer.primitives == other.pointer.primitives)
        #expect(stage.guided.checks.isEmpty)
    }

    @Test("What Guided finds in the cell before does not count in the next one")
    func cellBefore() throws {
        let stage = searchingStage(), before = try stage.guided.latest()
        stage.tap("Delete", "S")
        let frame = stage.frame, search = try stage.guided.latest()
        before.findButton()
        #expect(stage.frame == frame && stage.guided.checks.isEmpty)
        #expect(stage.guided.running.map(\.query) == [search.query], "the cell of A and S is still searched")
    }

    @Test("A bracket key goes to the other display, and what Guided finds after that does not count")
    func otherDisplay() throws {
        let stage = searchingStage(on: .twoDisplays), search = try stage.guided.latest()
        stage.tap("RightBracket")
        let frame = stage.frame
        #expect(frame?.geometry.display.id == 2 && frame?.stage == .fullGrid && frame?.guidance == nil)
        search.findButton()
        stage.guided.checks.last?.confirm()
        stage.settle()
        #expect(stage.frame == frame && stage.pointer.requests.isEmpty && stage.guided.running.isEmpty)
    }

    @Test("The search goes on during a key without a job, but then the pointer does not move by itself",
          arguments: ["P", "1", "Home"])
    func keyWithoutAJob(key: String) throws {
        let stage = searchingStage()
        #expect(stage.press(key) == stage.release(key))
        try stage.findButton()
        #expect(stage.frame?.guidance?.state == .proposed && stage.guided.checks.isEmpty)
        stage.tap("Space")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
    }

    @Test("Delete takes a suggestion back, and the small grid goes on, also once the pointer is there",
          arguments: [true, false])
    func back(pointerIsThere: Bool) throws {
        let stage = searchingStage(), frame = stage.frame
        try find(on: stage, pointerIsThere: pointerIsThere)
        stage.tap("Delete")
        #expect(stage.frame?.layout == frame?.layout && stage.frame?.guidance == nil)
        stage.tap("H")
        #expect(stage.guided.searches.count == 1)
    }

    @Test("While a click key is down, Delete takes back only that. The control that Tab has chosen stays")
    func deleteDuringThePress() throws {
        let stage = searchingStage(), controls = try findThreeControls(on: stage)
        stage.tap("Tab")
        stage.press("Space")
        stage.tap("Delete")
        stage.release("Space")
        #expect(stage.frame?.guidance?.choiceNumber == 2 && stage.guided.checks.isEmpty)
        stage.tap("Tab", "Space")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: controls[2].target))
        stage.expectAtRest()
    }

    /// The search has taken the middle of the cell, and no letter counted any more.
    @Test("If nothing is outlined after that Delete, the letters choose in the small grid again", arguments: [
        ("Tab", false, 0), ("C", false, 0), ("Tab", true, 1), ("C", true, 1),
    ])
    func lettersAfterDelete(key: String, isFound: Bool, steps: Int) throws {
        let stage = searchingStage(), before = stage.frame
        try stage.guided.latest().end(.noCandidate)
        stage.tap(key)
        if isFound { try stage.findButton() } else { try stage.guided.latest().end(.noCandidate) }
        stage.advance(by: .milliseconds(400))
        #expect(stage.frame?.guidance != nil && stage.frame?.stage == .resolved)
        stage.press("Space")
        for _ in 0..<steps { stage.tap("ArrowRight") }
        stage.tap("Delete")
        stage.release("Space")
        #expect(stage.frame?.guidance == nil && stage.frame?.layout == before?.layout)
        stage.tap("H")
        #expect(try stage.guided.latest().query.kind == .automatic && stage.pointer.events.isEmpty)
    }

    /// C does the same during the search of the cell. See `laterKey`.
    @Test("After a suggestion, C looks farther around the middle of the cell, and Delete goes back to the small grid",
          arguments: [true, false])
    func fartherSearch(pointerIsThere: Bool) throws {
        let stage = searchingStage(), frame = stage.frame
        try find(on: stage, pointerIsThere: pointerIsThere)
        stage.tap("C")
        let query = try stage.guided.latest().query
        #expect(query.kind == .manual && query.anchor == DesktopPoint(x: 1395, y: 28))
        #expect(query.area == DesktopRect(x: 1315, y: 0, width: 125, height: 108))
        #expect(stage.frame?.guidance?.state == .searching && stage.guided.running.map(\.query) == [query])
        stage.tap("Delete")
        #expect(stage.frame?.layout == frame?.layout && stage.frame?.guidance == nil)
    }

    private func find(on stage: RuntimeStage, pointerIsThere: Bool) throws {
        guard pointerIsThere else { return _ = try findThreeControls(on: stage) }
        try stage.findButton()
        try stage.confirmSuggestion()
    }

    /// The way of the pointer to the only control.
    enum Way: CaseIterable { case waitsForTheOverlay, controlIsChecked, controlIsConfirmed }
    /// What the person presses meanwhile.
    static let anyKeys = ["Delete", "C", "J", "V", "B", "Tab", "1", "Escape"]

    @Test("Any key keeps the pointer from going to the control. Otherwise, it does the same as without that move",
          arguments: anyKeys, Way.allCases)
    func interruption(key: String, on way: Way) throws {
        let stage = searchingStage()
        try interrupt(stage, on: way) { stage.meanwhile(.down(key)) }
        #expect(stage.pointer.primitives.isEmpty)

        let other = RuntimeStage(try .testing(["controls.moveToOnlyControl": false]), isGuided: true)
        chooseCell(on: other)
        try other.findButton()
        other.meanwhile(.down(key))
        other.settle()
        #expect(stage.frame == other.frame && stage.phase == other.phase)
    }

    /// The spot can have been moved before the search, too.
    @Test("An arrow key begins at the outlined control. Without one, it goes on from the moved spot",
          arguments: [true, false], ["Tab", "C"])
    func arrowKey(isFound: Bool, searchKey: String) throws {
        let stage = searchingStage()
        try stage.guided.latest().end(.noCandidate)
        stage.tap("ArrowDown", "ArrowDown", searchKey)
        #expect(stage.frame?.nudge?.way == [0, 2])
        if isFound { try stage.findButton() } else { try stage.guided.latest().end(.noCandidate) }
        stage.advance(by: .milliseconds(400))
        stage.tap("ArrowDown")
        let start = isFound ? button : DesktopPoint(x: 1395, y: 30)
        #expect(stage.frame?.markedPoint == DesktopPoint(x: start.x, y: start.y + 1))
        #expect(stage.frame?.nudge?.way == [0, isFound ? 1 : 3] && stage.frame?.guidance == nil)
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: start.x, y: start.y + 1)))
        stage.expectAtRest()
    }

    @Test("M and the drag key begin at the control if it is marked on screen, and otherwise in the middle of the cell",
          arguments: ["M", "U"], Way.allCases)
    func otherModes(key: String, way: Way) throws {
        let stage = searchingStage(), middle = DesktopPoint(x: 1395, y: 28)
        try interrupt(stage, on: way) { stage.typeMeanwhile(key) }
        // The app is asked about this new job of the control, too.
        if way != .waitsForTheOverlay { try stage.confirmSuggestion() }
        #expect(stage.pointer.moves.first == (way == .waitsForTheOverlay ? middle : button))
        #expect(stage.frame?.content == .freeMode || stage.frame?.dragPhase == "Holding the item")
        #expect(stage.frame?.guidance == nil)
    }

    @Test("A letter that comes too late to stop the pointer still chooses its own spot")
    func letterDuringTheMove() throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.pointer.once(.checked) { stage.meanwhile(.down("J")) }
        try stage.confirmSuggestion()
        stage.release("J")
        #expect(stage.guided.searches.map(\.query.anchor) == [DesktopPoint(x: 1406, y: 21)])
        #expect(stage.pointer.primitives == [.move(to: button)] && stage.phase == .modeOpen)
    }

    // MARK: Helpers

    /// Guided searches the cell of A and Y.
    private func searchingStage(on displays: DisplaySnapshot = .oneDisplay) -> RuntimeStage {
        let stage = RuntimeStage(displays: displays, isGuided: true)
        chooseCell(on: stage)
        return stage
    }

    private func chooseCell(on stage: RuntimeStage) {
        stage.guided.holdCellSearches()
        stage.openGrid()
        stage.tap("A", "Y")
    }

    /// The search finds one control, and the person does something before the pointer has arrived there.
    private func interrupt(_ stage: RuntimeStage, on way: Way, _ act: @escaping @Sendable () -> Void) throws {
        if way == .waitsForTheOverlay { stage.holdFrames() }
        try stage.findButton()
        if way == .controlIsConfirmed {
            return try stage.confirmSuggestion(isStillThere: {
                act()
                return true
            })
        }
        act()
        stage.showFrames()
        stage.guided.checks.last?.confirm()
        stage.settle()
    }

    /// The search of the cell ends with three controls, from left to right.
    @discardableResult
    private func findThreeControls(on stage: RuntimeStage) throws -> [GuidedTargetProposal] {
        try stage.guided.latest().findThree()
    }
}
