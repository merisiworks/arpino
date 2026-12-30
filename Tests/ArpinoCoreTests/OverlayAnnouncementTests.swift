import Testing
@testable import ArpinoCore

/// A person who does not see the overlay must hear what the app in front has answered. They know their own keys, so
/// VoiceOver is silent about these.
@Suite("What VoiceOver says by itself")
struct OverlayAnnouncementTests {
    private let found = "Target found · Space to click · Delete to undo · Escape to close"
    private let choosePoint = "Choose a small cell · Space to click · Return: Click · Delete to undo"
    private let typeLabel = "Quick Mode · Type a label · Tab to choose an area · Return: Click · Escape to close"
    private let typeLabelOrName
        = "Quick Mode · Type a label, or / to search · Tab to choose an area · Return: Click · Escape to close"
    private let returnAndEscape = " · Return: Click · Escape to close"

    // MARK: The person's own keys

    @Test("In the grid, in Continuous Grid and in Free Mode, the keys and movements are silent")
    func ownKeys() {
        let stage = RuntimeStage(.steady)
        stage.openGrid()
        stage.tap("A", "Y", "PageDown", "V", "Delete", "Delete", "B", "A", "Y", "H", "Tab", "B")
        #expect(stage.announcements.isEmpty)
        stage.tap("M")
        stage.press("D")
        stage.advance(by: .milliseconds(100))
        stage.release("D")
        #expect(stage.frame?.content == .freeMode && stage.pointer.moves.count > 10)
        // Only the opening of Free Mode.
        #expect(stage.announcements.count == 1)
    }

    @Test("If a mode opens out of another one, or on another display, VoiceOver reads its whole status")
    func changeOfTheMode() throws {
        let stage = RuntimeStage(displays: .twoDisplays)
        stage.openGrid()
        #expect(stage.announcements.isEmpty)
        for (key, beginning) in [
            ("RightBracket", "Display grid · Type a row key"), ("M", "Free Mode · Ready"),
            ("G", "Display grid · Type a row key"),
        ] {
            let count = stage.announcements.count
            stage.tap(key)
            let words = try #require(stage.announcements.last)
            #expect(stage.announcements.count == count + 1 && words == stage.frame?.spokenText)
            #expect(words.hasPrefix(beginning) && words.hasSuffix("Display 2 of 2"))
        }
    }

    @Test("From the window grid back to the whole display, VoiceOver reads the new grid")
    func otherScope() throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid()
        let count = stage.announcements.count
        stage.openGrid()
        #expect(stage.frame?.geometry.scope == .display && stage.announcements.count == count + 1)
        #expect(stage.announcements.last?.hasPrefix("Display grid · Type a row key") == true)
    }

    @Test("Of a nudge, VoiceOver says only the start, and which key clicks", arguments: [
        ("H", false, "Nudge. Release to click."), ("H", true, "Nudge. Space to click."),
        ("Space", true, "Nudge. Release to click."),
    ])
    func nudge(heldKey: String, isGuided: Bool, announcement: String) {
        let stage = RuntimeStage(isGuided: isGuided)
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press(heldKey)
        stage.tap("ArrowRight", "ArrowDown")
        #expect(stage.announcements == [announcement])
    }

    // MARK: Guided

    @Test("VoiceOver says once what Guided has found near the spot", arguments: [
        (nil, "Target found · Space to click · Delete to undo"),
        (.noCandidate, "No target here · C to look around · Space to click the exact spot"),
        (.outsideFrontWindow, "Outside the front window · Space to click the exact spot · Delete to undo"),
        (.incomplete, "Couldn't check the whole window · C to retry · Space to click the exact spot"),
    ] as [(GuidedTargetQueryOutcome?, String)])
    func search(answer: GuidedTargetQueryOutcome?, words: String) throws {
        let stage = searchingStage()
        #expect(stage.announcements.isEmpty)
        if let answer { try stage.guided.latest().end(answer) } else { try stage.findButton() }
        #expect(stage.announcements == ["\(words) · Escape to close"])
        // Another action, and a letter that does nothing here.
        stage.tap("PageDown", "J")
        #expect(stage.announcements.count == 1)
    }

    @Test("Of several controls in a cell, VoiceOver says which one is chosen")
    func severalControls() throws {
        let stage = cellStage(), search = try stage.guided.latest()
        search.end(.found((0..<2).map { index in
            let x = 1360 + 30 * Double(index)
            return GuidedTargetProposal(
                attempt: search.query.attempt, target: DesktopPoint(x: x, y: 24),
                controlFrame: DesktopRect(x: x - 5, y: 14, width: 20, height: 20),
                token: TargetCandidateToken(requestGeneration: 1, ordinal: UInt32(index)))
        }, isComplete: true))
        stage.tap("Tab", "Tab")
        #expect(stage.announcements == [1, 2, 1].map {
            "Target \($0) of 2 · Tab or Shift-Tab to choose · Space to click · Escape to close"
        })
    }

    @Test("If nothing was clicked because the control has changed, VoiceOver says so", arguments: [
        (.hasChanged, "Target changed or covered · C to search again"),
        (.unknown, "The app answered too slowly · C to search again"),
    ] as [(TargetChecks.Answer, String)])
    func refusedClick(answer: TargetChecks.Answer, words: String) throws {
        let stage = searchingStage()
        try stage.findButton()
        stage.tap("Space")
        stage.guided.checks.last?.end(answer)
        stage.settle()
        #expect(stage.announcements == [found, "\(words) · Space to click the exact spot · Escape to close"])
    }

    @Test("If the only control of a cell has changed, the small grid comes back, and VoiceOver says what to do in it")
    func refusalInACell() throws {
        let stage = cellStage()
        try stage.findButton()
        stage.guided.checks.last?.end(.hasChanged)
        stage.settle()
        #expect(stage.announcements == [found, choosePoint])
    }

    @Test("Each search has its own answer. VoiceOver says it even if it is the same as before", arguments: ["C", "H"])
    func sameAnswer(key: String) throws {
        // C searches at the same spot again. After the control of a cell, H chooses the spot at the same button.
        let stage = key == "C" ? searchingStage() : cellStage()
        try stage.findButton()
        stage.press(key)
        stage.release(key)
        #expect(stage.frame?.guidance?.state == .searching && stage.announcements == [found])
        try stage.findButton()
        #expect(stage.announcements == [found, found])
    }

    // MARK: Quick Mode

    @Test("VoiceOver says once that the labels are ready")
    func labels() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        #expect(stage.announcements.isEmpty)
        try search.find(.named)
        #expect(stage.announcements == [typeLabelOrName])
    }

    @Test("While a label is typed, VoiceOver waits until a control is chosen or no label fits")
    func typing() throws {
        let stage = RuntimeStage()
        // With 20 controls, some labels have two letters.
        try stage.openQuickMode(.init(count: 20))
        #expect(stage.labels.suffix(2) == ["YF", "YG"])
        stage.tap("Y", "Delete", "Y")
        #expect(stage.announcements == [typeLabel])
        stage.tap("F", "PageUp", "PageUp")
        #expect(stage.announcements.dropFirst() == [
            "Quick Mode · Typed YF · Space to click · Z to double-click · N to right-click · X to middle-click"
                + returnAndEscape,
        ])
        // These letters are too many.
        stage.tap("G", "H")
        #expect(stage.announcements.dropFirst(2) == [
            "Quick Mode · Typed YF · No matches · Delete to correct" + returnAndEscape,
        ])
    }

    @Test("During a search by name, VoiceOver speaks as soon as one control is left, and not again for each letter")
    func names() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        // All three names have an E, but only Export has an X.
        stage.tap("Slash", "E")
        #expect(stage.announcements == [typeLabelOrName])
        stage.tap("X", "P")
        #expect(stage.chosenLabel == "D")
        #expect(stage.announcements.dropFirst() == [
            "Quick Mode · Search ex · Space to click" + returnAndEscape,
        ])
        stage.tap("Q", "Q")
        #expect(stage.announcements.dropFirst(2) == [
            "Quick Mode · Search expq · No matches · Delete to correct" + returnAndEscape,
        ])
    }

    @Test("If there is nothing to label, VoiceOver says why, also for one area after the other")
    func nothingToLabel() throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode().end(.empty)
        for area in ["H", "J"] {
            stage.tap("Tab", area)
            try stage.controls.latest().end(.empty)
        }
        let areas = "Choose an area · Type its key · Delete to go back"
        let nothingThere = "Quick Mode · No controls in this area · Return for the grid"
            + " · Delete for the whole window · Escape to close"
        #expect(stage.announcements == [
            "Quick Mode · No controls found · Return for the grid · Tab to choose an area · Escape to close",
            areas, nothingThere, areas, nothingThere,
        ])
    }

    @Test("If a check refuses the click on a label, VoiceOver says why as soon as there are new labels", arguments: [
        (.hasChanged, "The control changed"), (.unknown, "The app didn't answer"),
    ] as [(TargetChecks.Answer, String)])
    func refusedLabel(answer: TargetChecks.Answer, reason: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        stage.tap("A", "Space")
        stage.controls.checks.last?.end(answer)
        stage.settle()
        #expect(stage.announcements.count == 2)
        try stage.controls.latest().find()
        #expect(stage.announcements.count == 3)
        let said = try #require(stage.announcements.last)
        #expect(said.hasPrefix("Quick Mode · \(reason) · Nothing was clicked · Type a label"))
    }

    @Test("After a click on a checkbox, VoiceOver says that the labels are ready for the next one")
    func nextCheckbox() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .checkBox]))
        stage.tap("B", "A", "Space")
        #expect(stage.announcements.count == 2)
        try stage.confirmControl()
        #expect(stage.announcements.dropFirst(2) == [
            "Quick Mode · Type a label · Tab to choose an area · B to stop · Picking checkboxes" + returnAndEscape,
        ])
    }

    // MARK: Helpers

    /// Guided searches around the spot of A, Y and H.
    private func searchingStage() -> RuntimeStage {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("A", "Y", "H")
        return stage
    }

    /// Guided searches the cell of A and Y.
    private func cellStage() -> RuntimeStage {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        stage.openGrid()
        stage.tap("A", "Y")
        return stage
    }
}
