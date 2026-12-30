import Testing
@testable import ArpinoCore

/// A suggestion never clicks by itself. The person sees it first and then presses a click key. The app is asked once
/// more whether the control is still there, before the pointer goes there and right before the button goes down.
@Suite("Clicking what Guided suggests")
struct SuggestionClickTests {
    /// The spot of A, Y and H, and the button that Guided finds close to it.
    private let spot = DesktopPoint(x: 1384, y: 21)
    private let button = ManualGuidedSearches.button.point

    // MARK: The click

    @Test("The release of the next click key clicks the control, after the app has confirmed it")
    func click() throws {
        let stage = searchingStage(), control = try stage.findButton()
        stage.press("Space")
        #expect(stage.guided.checks.isEmpty)
        stage.release("Space")
        #expect(stage.guided.checks.map(\.control) == [control] && stage.pointer.events.isEmpty)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
        #expect(stage.guided.looks.moments == [.beforeTheMove, .beforeThePress])
        #expect(stage.guided.endedAttempts.contains(control.attempt))
        stage.expectAtRest()
    }

    /// When the person chooses the action.
    enum ActionMoment: CaseIterable { case beforeTheLetters, beforeTheRelease, duringTheSearch, afterTheAnswer }

    @Test("Return does the chosen action and a click key its own, on a found control as on the exact spot", arguments: [
        ("", "Space", .click()), ("", "Return", .click()), ("", "Z", .click(count: 2)), ("", "X", .click(.middle)),
        ("", "N", .click(.secondary)),
        ("PageUp", "Return", []), ("PageUp", "Space", .click()),
        ("PageDown V", "Return", .click(.secondary, count: 2)), ("PageDown V", "X", .click(.middle)),
    ] as [(String, String, [PointerEffectPrimitive])], ActionMoment.allCases)
    func action(
        chosen: (keys: String, clickKey: String, action: [PointerEffectPrimitive]), at moment: ActionMoment
    ) throws {
        for isFound in [true, false] {
            let stage = RuntimeStage(isGuided: true)
            func choose(at time: ActionMoment) {
                if time == moment { for key in chosen.keys.split(separator: " ") { stage.tap(String(key)) } }
            }
            stage.openGrid()
            choose(at: .beforeTheLetters)
            stage.tap("A", "Y")
            stage.press("H")
            choose(at: .beforeTheRelease)
            stage.release("H")
            choose(at: .duringTheSearch)
            if isFound { try stage.findButton() } else { try stage.guided.latest().end(.noCandidate) }
            choose(at: .afterTheAnswer)
            stage.tap(chosen.clickKey)
            if isFound { try stage.confirmSuggestion() }
            #expect(stage.pointer.primitives == [.move(to: isFound ? button : spot)] + chosen.action)
            stage.expectAtRest()
        }
    }

    @Test("Return counts right after the action has changed, but it clicks only once the overlay shows the change",
          arguments: [true, false])
    func rightAfterTheAction(isFound: Bool) throws {
        let stage = searchingStage()
        if isFound { try stage.findButton() } else { try stage.guided.latest().end(.noCandidate) }
        stage.holdFrames()
        stage.tap("PageDown", "Return")
        #expect(stage.guided.checks.isEmpty && stage.pointer.requests.isEmpty)
        stage.showFrames()
        if isFound { try stage.confirmSuggestion() }
        #expect(stage.pointer.primitives == .click(.secondary, at: isFound ? button : spot))
        stage.expectAtRest()
    }

    @Test("If a click key does something else than Return, the overlay says so before the click",
          arguments: [true, false])
    func clickKeyWithItsOwnAction(isFound: Bool) throws {
        let stage = searchingStage()
        if isFound { try stage.findButton() } else { try stage.guided.latest().end(.noCandidate) }
        stage.tap("PageDown")
        #expect(stage.frame?.action == .click(.secondary, .one))
        stage.holdFrames()
        stage.tap("Z")
        #expect(stage.frame?.visibleStatusText == "\(isFound ? "Target selected" : "Release to click") · Double-click")
        #expect(stage.frame?.action == .click(.primary, .two))
        #expect(stage.guided.checks.isEmpty && stage.pointer.requests.isEmpty)
        // The click is decided, so these keys change nothing any more.
        let frame = stage.frame
        stage.tap("PageDown", "PageUp", "V")
        #expect(stage.frame == frame)
        stage.showFrames()
        if isFound { try stage.confirmSuggestion() }
        #expect(stage.pointer.primitives == .click(count: 2, at: isFound ? button : spot))
        stage.expectAtRest()
    }

    @Test("While a click key is down, its action stays as it is",
          arguments: ["Space", "Return"], ["PageUp", "PageDown", "V"])
    func actionStaysDuringThePress(clickKey: String, key: String) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.press(clickKey)
        let frame = stage.frame
        stage.tap(key)
        #expect(stage.frame == frame)
        stage.release(clickKey)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
        stage.expectAtRest()
    }

    @Test("While clicks are off, Guided only shows what it finds", arguments: [true, false])
    func clicksOff(isFound: Bool) throws {
        let stage = searchingStage(clicksAreOn: false)
        if isFound { try stage.findButton() } else { try stage.guided.latest().end(.noCandidate) }
        let frame = stage.frame
        #expect(frame?.guidance?.clicksAreOn == false)
        stage.tap("Space", "Return", "Z")
        #expect(stage.frame == frame)
        stage.tap("PageDown", "Return")
        #expect(stage.frame?.action == .click(.secondary, .one))
        #expect(stage.guided.checks.isEmpty && stage.pointer.requests.isEmpty)
    }

    // MARK: What the press decides

    /// What Guided is doing when the click key goes down.
    enum Phase: CaseIterable { case letterIsDown, searching, foundButNotShown, foundNothing }

    @Test("A click key that goes down before a control is marked clicks the exact spot, whatever is found meanwhile",
          arguments: Phase.allCases, ["Space", "Return"])
    func exactSpot(phase: Phase, key: String) throws {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        if phase != .letterIsDown { stage.release("H") }
        switch phase {
        case .letterIsDown, .searching: break
        case .foundButNotShown:
            stage.holdFrames()
            try stage.findButton()
        case .foundNothing: try stage.guided.latest().end(.noCandidate)
        }
        stage.press(key)
        stage.showFrames()
        #expect(stage.frame?.guidance == nil && stage.frame?.markedPoint == spot)
        #expect(stage.frame?.visibleStatusText == "Release to click")
        if phase == .searching { try stage.guided.latest().findButton() }
        if phase == .letterIsDown { stage.release("H") }
        #expect(stage.pointer.requests.isEmpty)
        stage.release(key)
        #expect(stage.pointer.primitives == .click(at: spot) && stage.guided.checks.isEmpty)
        stage.expectAtRest()
    }

    @Test("While the key is down, the other keys change nothing", arguments: ["J", "Tab", "C", "PageDown", "Return"])
    func keyDuringThePress(key: String) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.press("Space")
        let frame = stage.frame
        stage.tap(key)
        #expect(stage.frame == frame)
        stage.release("Space")
        #expect(stage.guided.checks.count == 1 && stage.guided.searches.count == 1)
    }

    /// What has come of the search when the click key goes down.
    enum Answer: CaseIterable { case none, nothing, control }

    @Test("Delete takes back only the click key that is down. The letters before it stay, and so does the outline",
          arguments: Answer.allCases, ["Space", "Return"])
    func deleteDuringThePress(answer: Answer, key: String) throws {
        let stage = searchingStage()
        if answer == .nothing { try stage.guided.latest().end(.noCandidate) }
        if answer == .control { try stage.findButton() }
        let before = stage.frame
        stage.press(key)
        stage.tap("Delete")
        #expect(stage.frame?.guidance == (answer == .control ? before?.guidance : nil))
        #expect(stage.frame?.layout == before?.layout && stage.frame?.markedPoint == before?.markedPoint)
        stage.release(key)
        #expect(stage.guided.checks.isEmpty && stage.pointer.events.isEmpty)
        stage.tap(key)
        if answer == .control { try stage.confirmSuggestion() }
        #expect(stage.pointer.primitives == .click(at: answer == .control ? button : spot))
        stage.expectAtRest()
    }

    @Test("If an arrow key has left the control meanwhile, Delete goes back to the letters")
    func deleteAfterAStep() throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.press("Space")
        stage.tap("ArrowRight", "ArrowRight", "Delete")
        #expect(stage.frame?.guidance == nil && stage.frame?.nudge == nil && stage.frame?.markedPoint == spot)
        stage.release("Space")
        #expect(stage.guided.checks.isEmpty && stage.pointer.events.isEmpty)
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    // MARK: The last check

    @Test("If the app says no, the overlay says why, and the next click key takes the exact spot", arguments: [
        (.hasChanged, .changed), (.unknown, .expired),
    ] as [(TargetChecks.Answer, OverlayGuidanceState)])
    func refusal(answer: TargetChecks.Answer, state: OverlayGuidanceState) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.tap("Space")
        stage.guided.checks.last?.end(answer)
        stage.settle()
        #expect(stage.frame?.guidance?.state == state && stage.frame?.guidance?.proposedPoint == nil)
        // Right after that, a key can still be meant for the suggestion.
        stage.tap("Space")
        #expect(stage.pointer.events.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap("Space")
        #expect(stage.guided.checks.count == 1 && stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    /// In a list that scrolls, the same place can belong to another row now.
    @Test("If the page moves while the key is down or the click waits for the overlay, the click is taken back",
          arguments: [false, true])
    func movedPage(keyIsUp: Bool) throws {
        let stage = searchingStage()
        try stage.findButton()
        if keyIsUp { stage.holdFrames() }
        // The overlay must show the double click first.
        stage.press("Z")
        if keyIsUp { stage.release("Z") }
        stage.runtime.pageMayMove()
        #expect(stage.frame?.guidance?.state == .changed)
        if keyIsUp { stage.showFrames() } else { stage.release("Z") }
        #expect(stage.pointer.events.isEmpty && stage.guided.checks.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    /// By the last look, the page can be still again, and the app says only what is at that place now.
    @Test("The same is true if the page moves while the click is on its way, until the button is down",
          arguments: [false, true])
    func movedPageBeforeThePress(hasMoved: Bool) throws {
        let stage = searchingStage(), runtime = stage.runtime
        try stage.findButton()
        stage.tap("Space")
        // The look before the move waits for the test.
        if hasMoved {
            stage.pointer.once(.preparing, of: { $0.primitive.isPress }) { runtime.pageMayMove() }
        } else {
            runtime.pageMayMove()
        }
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == (hasMoved ? [.move(to: button)] : []))
        #expect(stage.frame?.guidance?.state == .changed)
    }

    @Test("A page that moves before the click key, or once the button is down, takes nothing back")
    func movedPageAtAnotherTime() throws {
        let stage = searchingStage(), runtime = stage.runtime
        try stage.findButton()
        let frame = stage.frame
        runtime.pageMayMove()
        #expect(stage.frame == frame)
        stage.tap("Space")
        stage.pointer.once(.preparing, of: { $0.primitive.isRelease }) { runtime.pageMayMove() }
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
        stage.expectAtRest()
    }

    @Test("If the control goes away before the button is down, there is no click, and the exact spot is still there",
          arguments: [(0, []), (1, [.move(to: ManualGuidedSearches.button.point)])]
              as [(Int, [PointerEffectPrimitive])])
    func goneBeforeThePress(event: Int, before: [PointerEffectPrimitive]) throws {
        let stage = searchingStage(), isThere = Locked(event != 0)
        try stage.findButton()
        stage.tap("Space")
        if event == 1 { stage.pointer.once(.posted) { isThere.value = false } }
        try stage.confirmSuggestion(isStillThere: { isThere.value })
        #expect(stage.pointer.primitives == before)
        #expect(stage.frame?.guidance?.state == .changed && stage.status == .modeOpen)
        stage.advance(by: .milliseconds(400))
        stage.tap("Space")
        #expect(Array(stage.pointer.primitives.dropFirst(before.count)) == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("If the control goes away while the button is down, the click is completed")
    func goneBeforeTheRelease() throws {
        let stage = searchingStage(), isThere = Locked(true)
        try stage.findButton()
        stage.tap("Space")
        stage.pointer.once(.preparing, of: { $0.primitive.isRelease }) { isThere.value = false }
        try stage.confirmSuggestion(isStillThere: { isThere.value })
        #expect(stage.pointer.primitives == .click(at: button) && stage.status == .ready)
        stage.expectAtRest()
    }

    @Test("While the control is checked, other keys change nothing",
          arguments: ["Space", "Return", "C", "Tab", "J", "V", "Delete", "ArrowUp"])
    func keyDuringTheCheck(key: String) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.tap("Space")
        let frame = stage.frame
        stage.tap(key)
        #expect(stage.frame == frame && stage.guided.checks.count == 1 && stage.guided.searches.count == 1)
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: button))
    }

    @Test("Escape still takes the click back while the control is checked")
    func escapeDuringTheCheck() throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.tap("Space", "Escape")
        try stage.confirmSuggestion()
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    // MARK: In the grid of a window

    /// The spot of A, A and A in the window, and a button close to it.
    private let windowButton = (
        frame: DesktopRect(x: 110, y: 104, width: 20, height: 20), point: DesktopPoint(x: 120, y: 114))

    @Test("There, the click on a control needs no answer about the window")
    func window() throws {
        let (stage, window) = try suggestingInAWindow()
        #expect(try stage.guided.latest().query.area == DesktopRect(x: 100, y: 100, width: 22.5, height: 14.0625))
        stage.tap("Space")
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == .click(at: windowButton.point) && window.checkedPoints.isEmpty)
        stage.expectAtRest()
    }

    /// When the window changes. Nobody has told Arpino yet.
    enum Moment: CaseIterable { case duringTheSearch, beforeTheKey, duringTheCheck }

    @Test("If the window has changed, nothing is suggested or clicked, even before Arpino hears of it",
          arguments: Moment.allCases)
    func changedWindow(at moment: Moment) throws {
        let (stage, window) = try suggestingInAWindow(finds: moment != .duringTheSearch)
        if moment == .duringTheCheck { stage.tap("Space") }
        let frame = stage.frame
        window.change()
        switch moment {
        case .duringTheSearch: try stage.guided.latest().find(windowButton.frame, at: windowButton.point)
        case .beforeTheKey: stage.tap("Space")
        case .duringTheCheck:
            try stage.confirmSuggestion()
            #expect(stage.status == .modeClosed(.clickCancelledByWindowChange) && stage.pointer.events.isEmpty)
            return stage.expectAtRest()
        }
        #expect(stage.frame == frame && stage.guided.checks.isEmpty)
        try stage.windows.latest().reportChange()
        // The grid looks for another window, and there is none.
        try stage.windows.latest().fail()
        stage.expectAtRest()
    }

    // MARK: Helpers

    /// Guided searches around the spot of A, Y and H.
    private func searchingStage(clicksAreOn: Bool = true) -> RuntimeStage {
        let stage = RuntimeStage(clicksAreOn: clicksAreOn, isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y", "H")
        return stage
    }

    /// The same around the spot of A, A and A in the grid of a window. The window answers only when the test wants it.
    private func suggestingInAWindow(finds: Bool = true) throws -> (RuntimeStage, ManualWindow) {
        let stage = RuntimeStage(isGuided: true), window = ManualWindow()
        try stage.openWindowGrid(in: window)
        stage.tap("A", "A", "A")
        if finds { try stage.guided.latest().find(windowButton.frame, at: windowButton.point) }
        return (stage, window)
    }
}
