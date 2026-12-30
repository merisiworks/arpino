import Testing
@testable import ArpinoCore

/// Slash begins a search for a control by its name. `QuickModeSearchTests` has the rules for the names themselves.
@Suite("Searching a control by its name")
struct QuickModeSearchModeTests {
    @Test("As soon as only one name fits, its control is chosen, and a click key clicks it")
    func search() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("Slash", "E")
        #expect(stage.labels == ["A", "S", "D"] && stage.chosenLabel == nil, "every name has an E")
        // Without a search, X is the key for a middle click.
        stage.tap("X")
        #expect(stage.labels == ["D"] && stage.chosenLabel == "D" && stage.controls.checks.isEmpty)
        stage.tap("Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 365, y: 198)))
        stage.expectAtRest()
    }

    @Test("A control with exactly the typed name is chosen among longer names, and a click key clicks it")
    func exactName() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, names: ["Save As…", "Save"]))
        stage.tap("Slash", "S", "A", "V", "E")
        #expect(stage.labels == ["A", "S"] && stage.chosenLabel == "S")
        stage.tap("Return")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 275, y: 198)))
        stage.expectAtRest()
    }

    /// "Save" is also a part of "Don't Save". A macro must not click that one if there is no "Save".
    @Test("After two slashes, only a control with exactly the typed name is chosen", arguments: SearchStart.allCases, [
        (["Cancel", "Don't Save"], nil), (["Save As…", "Don't Save"], nil), (["Save", "Save"], nil),
        (["Cancel", "Save"], "S"), (["Save As…", "Save"], "S"),
    ] as [([String], String?)])
    func exactSearch(start: SearchStart, example: (names: [String], label: String?)) throws {
        let controls = ManualControlSearches.Controls(count: 2, names: example.names)
        let stage = try start.type(["Slash", "Slash", "S", "A", "V", "E"], in: controls)
        #expect(stage.chosenLabel == example.label)
        #expect(stage.quickStatus.hasPrefix("Quick Mode · Exact name save · "))
        stage.tap("Return")
        guard example.label != nil else { return #expect(stage.controls.checks.isEmpty) }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 275, y: 198)))
        stage.expectAtRest()
    }

    @Test("If the name of another control is missing, only a control with exactly the typed name is chosen")
    func missingName() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 3, names: ["Save As…", "Open"], hasAllNames: false))
        stage.tap("Slash", "S", "A", "V", "E", "Return")
        #expect(stage.labels == ["A"] && stage.chosenLabel == nil && stage.controls.checks.isEmpty)
        #expect(stage.quickStatus
            == "Quick Mode · Search save · Keep typing · Some names are missing · Return: Click · Escape to close")
        stage.tap("A", "S")
        #expect(stage.chosenLabel == "A")
    }

    @Test("A label that was chosen before the search is forgotten, and Return does not click it",
          arguments: [[], ["Cancel", "Export"]])
    func labelBeforeTheSearch(names: [String]) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, names: names))
        stage.tap("A")
        #expect(stage.chosenLabel == "A")
        for keys in [["Slash"], ["S", "A", "V", "E"]] {
            for key in keys { stage.tap(key) }
            #expect(stage.chosenLabel == nil)
            stage.advance(by: .milliseconds(700))
            stage.tap("Return")
            #expect(stage.controls.checks.isEmpty && stage.pointer.requests.isEmpty)
        }
    }

    @Test("A click key does nothing before the overlay shows what the search has found", arguments: ["Space", "Return"])
    func clickBeforeTheOverlay(key: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.holdFrames()
        stage.tap("Slash", "E", "X", key)
        stage.showFrames()
        #expect(stage.chosenLabel == "D" && stage.controls.checks.isEmpty)
        stage.tap(key)
        #expect(stage.controls.checks.count == 1)
    }

    /// B would keep the labels after a click on a checkbox, so that the next one can be chosen.
    @Test("A search can also begin from the areas. It ends the picking of checkboxes, as it does everywhere")
    func searchFromTheAreas() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .button], names: ["Visible", "Save"]))
        stage.tap("B", "Tab", "Slash")
        // V would do something else without the search.
        stage.tap("V", "I")
        try stage.controls.latest().find(.init(count: 2, roles: [.checkBox, .button], names: ["Visible", "Save"]))
        #expect(stage.chosenLabel == "A" && stage.quickStatus.hasPrefix("Quick Mode · Search vi · "))
        stage.tap("Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 185, y: 198)))
        stage.expectAtRest()
    }

    @Test("If no name fits, there is nothing to click until Delete has taken back the wrong letter")
    func wrongLetter() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("Slash", "E", "X", "Q", "Space")
        #expect(stage.labels.isEmpty && stage.controls.checks.isEmpty)
        stage.tap("Delete")
        #expect(stage.chosenLabel == "D")
    }

    @Test("During a search, every letter is text, whatever it does otherwise", arguments: [
        "Z", "X", "V", "B", "C", "M", "U", "G", "1",
    ])
    func letters(key: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .button], names: ["zxvbcmug1", "other"]))
        stage.tap("Slash")
        #expect(stage.press(key) == .consume && stage.release(key) == .consume)
        #expect(stage.quickStatus.hasPrefix("Quick Mode · Search \(key.lowercased()) · "))
        #expect(stage.chosenLabel == "A" && stage.controls.checks.isEmpty)
    }

    @Test("With Shift, a key types its other character. A sign such as & is no text, and a digit of the keypad is")
    func shiftInAName() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 3, names: ["R&D", "R7D", "R2D"]))
        stage.tap("Slash", "R")
        stage.tap("7", with: [.shift])
        #expect(stage.quickStatus.contains("Search r · "))
        stage.tap("D", with: [.shift])
        #expect(stage.quickStatus.contains("Search rd") && stage.chosenLabel == "A")
        stage.tap("Delete", "Keypad7", "D")
        #expect(stage.quickStatus.contains("Search r7d") && stage.chosenLabel == "S")
        stage.tap("Space")
        #expect(stage.controls.checks.map(\.control.labelText) == ["S"])
    }

    /// The keys wait until Arpino knows the front window. The person has seen nothing yet.
    @Test("A sign in a name that waits is no text either, so one Delete ends that search",
          arguments: [[], [.shift]] as [Set<KeyModifier>])
    func signThatWaits(modifiers: Set<KeyModifier>) throws {
        let stage = RuntimeStage()
        stage.open(.quick)
        stage.tap("Slash")
        stage.tap("7", with: modifiers)
        stage.tap("Delete")
        try stage.windows.latest().find(ManualWindow(isReplacement: true))
        try stage.controls.latest().find(.init(count: 2, names: ["Delete", "Azure"]))
        stage.settle()
        #expect(stage.quickStatus.contains("Type a name without spaces") == modifiers.isEmpty)
    }

    @Test("Delete goes back to the labels when no text is left, and the letters are labels again")
    func back() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("Slash", "S", "Delete", "Delete")
        #expect(stage.labels == ["A", "S", "D"] && stage.quickStatus.contains("Type a label"))
        stage.tap("A")
        #expect(stage.quickStatus.contains("Typed A"))
    }

    @Test("While no text is typed, Tab does nothing, and Delete only ends the search")
    func withoutText() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        // In an area, a Delete without a search would show the whole window again.
        stage.tap("Tab", "H")
        try stage.controls.latest().find(.init(names: ["Export"]))
        stage.tap("Slash")
        let frame = stage.frame
        stage.tap("Tab")
        #expect(stage.frame == frame)
        stage.tap("Delete")
        #expect(stage.quickStatus.contains("Type a label") && stage.controls.searches.count == 2)
    }

    @Test("If the found control has changed, the text stays, and what follows it at once does nothing")
    func changedControl() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("Slash", "E", "X", "Space")
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        let why = "Quick Mode · The control changed · Nothing was clicked"
        for _ in 1...2 {
            stage.tap("1", "E", "M")
            #expect(stage.quickStatus == "\(why) · Search ex · Loading names…")
            stage.advance(by: .milliseconds(100))
        }
        try stage.controls.latest().find(.named)
        #expect(stage.quickStatus.hasPrefix("\(why) · Search ex · ") && stage.chosenLabel == "D")
        stage.advance(by: .milliseconds(400))
        stage.tap("P")
        #expect(stage.quickStatus.hasPrefix("Quick Mode · Search exp · ") && stage.chosenLabel == "D")
    }

    @Test("If the person has begun the next search behind a refused click, the text of the first one is gone")
    func nextSearch() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("Slash", "E", "X", "Space", "Slash", "S")
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        #expect(stage.quickStatus.hasSuffix("Nothing was clicked · Type a name without spaces · Loading names…"))
        stage.advance(by: .milliseconds(400))
        stage.tap("S")
        #expect(stage.quickStatus == "Quick Mode · Search s · Loading names…")
        try stage.controls.latest().find(.named)
        #expect(stage.chosenLabel == "S" && stage.pointer.requests.isEmpty)
    }

    /// When the person begins the next search. The app refuses the click on a control.
    enum NextSearch: CaseIterable {
        case whileTheClickKeyIsDown, beforeTheAnswer, beforeTheAnswerWhilePicking, atOnce, afterAPause

        var isBeforeTheAnswer: Bool { self != .atOnce && self != .afterAPause }
    }

    /// Without the search, M would open Free Mode, and E would press the middle button there.
    @Test("After a click that was refused, a name can be searched, and no letter of it does anything else",
          arguments: NextSearch.allCases, [false, true])
    func searchAfterARefusal(moment: NextSearch, isInAnArea: Bool) throws {
        let stage = RuntimeStage(), controls = ManualControlSearches.Controls(
            count: 2, roles: [.checkBox, .button], names: ["Delete", "Menu"])
        try stage.openQuickMode(controls)
        if isInAnArea {
            stage.tap("Tab", "D")
            try stage.controls.latest().find(controls)
        }
        let area = try stage.controls.latest().area
        #expect((area != nil) == isInAnArea)
        if moment == .beforeTheAnswerWhilePicking { stage.tap("B") }
        stage.tap("A")
        stage.press("Space")
        if moment == .whileTheClickKeyIsDown { stage.tap("Slash", "M", "E") }
        stage.release("Space")
        if moment == .beforeTheAnswer { stage.tap("Slash", "M", "E") }
        if moment == .beforeTheAnswerWhilePicking { stage.tap("S", "Slash", "M", "E") }
        #expect(stage.controls.checks.count == 1)
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        switch moment {
        case _ where moment.isBeforeTheAnswer:
            // The search is open, but a part of the name is lost. So the rest of it does not count either.
            let why = "The control changed · Nothing was clicked"
            #expect(stage.quickStatus == "Quick Mode · \(why) · Type a name without spaces · Loading names…")
            stage.tap("N", "U", "Space")
            #expect(stage.quickStatus == "Quick Mode · \(why) · Type a name without spaces · Loading names…")
            stage.advance(by: .milliseconds(400))
        case .atOnce: stage.tap("Slash")
        default:
            stage.advance(by: .milliseconds(450))
            stage.tap("Slash")
        }
        stage.tap("M", "E")
        #expect(stage.quickStatus == "Quick Mode · Search me · Loading names…")
        #expect(try stage.controls.latest().area == area && stage.controls.searches.count == (isInAnArea ? 3 : 2))
        try stage.controls.latest().find(controls)
        #expect(stage.chosenLabel == "S" && stage.pointer.requests.isEmpty)
        stage.tap("Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives.count(where: \.isPress) == 1 && stage.controls.checks.count == 2)
        stage.expectAtRest()
    }

    /// What takes the labels away while the person looks at them.
    enum LossOfTheLabels: CaseIterable {
        case scroll, otherWindow, otherWindowAndScroll
        /// The person types between the change of the window and its report.
        case otherWindowInAMoment
    }

    /// Delete has the label A. Without the search, A would choose it, and Z would ask for a double click. In another
    /// window, the letters right after the change can be meant for the old one, but they may not choose anything. The
    /// second slash counts all the same, because it only asks for the whole name.
    @Test("If the labels have just gone, the key of the search still begins one, and no letter of the name clicks",
          arguments: LossOfTheLabels.allCases, [["Slash"], ["Slash", "Slash"]])
    func searchAfterTheLabels(loss: LossOfTheLabels, start: [String]) throws {
        let stage = RuntimeStage(), controls = ManualControlSearches.Controls(count: 2, names: ["Delete", "Azure"])
        let window = try stage.openQuickMode(controls), keys = start + ["A"]
        switch loss {
        case .scroll: stage.runtime.pageScrolled()
        case .otherWindowInAMoment:
            window.change()
            for key in keys { stage.tap(key) }
            #expect(stage.windows.all.count == 1)
            try stage.windows.latest().reportChange()
            try stage.windows.latest().find()
        case .otherWindow, .otherWindowAndScroll:
            try stage.windows.latest().reportChange()
            try stage.windows.latest().find()
            guard loss == .otherWindowAndScroll else { break }
            try stage.controls.latest().find(controls)
            stage.runtime.pageScrolled()
        }
        try stage.controls.latest().find(controls)
        if loss != .otherWindowInAMoment { for key in keys { stage.tap(key) } }
        stage.advance(by: .milliseconds(450))
        stage.tap("Z")
        let name = loss == .scroll ? "az" : "z", isExact = start.count > 1
        #expect(stage.quickStatus.contains(isExact ? "Exact name \(name)" : "Search \(name)"))
        #expect(stage.pointer.requests.isEmpty && stage.controls.checks.isEmpty)
        #expect(stage.chosenLabel == (isExact ? nil : "S"))
        stage.tap("Escape")
        stage.expectAtRest()
    }

    /// While Arpino looks for the front window, another one comes to the front.
    @Test("What was typed for one window does not count in the next one. An open search stays open, without its text",
          arguments: ["Slash A Z", "A Slash A Z", "Slash Slash A Z", "Slash Slash Delete A Z"])
    func windowIsReplacedDuringTheSearch(typed: String) throws {
        let stage = RuntimeStage()
        stage.open(.quick)
        for key in typed.split(separator: " ") { stage.tap(String(key)) }
        try stage.windows.latest().find(ManualWindow(isReplacement: true))
        try stage.controls.latest().find(.init(count: 2, names: ["Delete", "Azure"]))
        stage.settle()
        let isExact = typed.hasPrefix("Slash Slash A")
        let status = isExact ? "Type the whole name without spaces" : "Type a name without spaces"
        #expect(stage.quickStatus.contains(status))
        // Somebody who types without looking goes on.
        stage.tap("U", "Z", "Space")
        #expect(stage.quickStatus.contains(status) && stage.controls.checks.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap("A", "Z")
        #expect(stage.quickStatus.contains(isExact ? "Exact name az" : "Search az"))
        #expect(stage.chosenLabel == (isExact ? nil : "S") && stage.pointer.requests.isEmpty)
    }

    @Test("The window can also change between the two slashes. The search for the whole name begins all the same",
          arguments: [["Slash"], ["Slash", "A"]])
    func secondSlashInTheNextWindow(typed: [String]) throws {
        let stage = RuntimeStage()
        stage.open(.quick)
        for key in typed { stage.tap(key) }
        try stage.windows.latest().find(ManualWindow(isReplacement: true))
        try stage.controls.latest().find(.init(count: 2, names: ["Delete", "Azure"]))
        stage.tap("Slash", "A")
        #expect(stage.quickStatus.contains("Type the whole name without spaces"))
        stage.advance(by: .milliseconds(400))
        stage.tap("A", "Slash", "Z")
        #expect(stage.quickStatus.contains("Exact name az") && stage.chosenLabel == nil)
        #expect(stage.pointer.requests.isEmpty && stage.controls.checks.isEmpty)
    }

    /// A would choose a label, and Z would ask for a double click.
    @Test("If no control has a name, the overlay says so, and no letter does anything, however slowly it comes",
          arguments: SearchStart.allCases)
    func withoutNames(start: SearchStart) throws {
        let stage = try start.type(["Slash"], in: .init(count: 2))
        for _ in 0..<2 {
            stage.tap("A", "Z", "Space", "Return", "Tab", "Slash")
            #expect(stage.quickStatus == "Quick Mode · No names to search · Delete to go back · Escape to close")
            #expect(stage.labels.isEmpty && stage.controls.checks.isEmpty)
            stage.advance(by: .milliseconds(450))
        }
        // The Delete can be meant for one of the letters. Then the rest of the word follows at once.
        stage.tap("Delete", "A", "Z")
        #expect(stage.labels == ["A", "S"] && stage.chosenLabel == nil && stage.controls.checks.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap("A")
        #expect(stage.chosenLabel == "A")
    }

    @Test("What was typed while no control had a name belongs to the name in the next search",
          arguments: SearchStart.allCases)
    func textWithoutNames(start: SearchStart) throws {
        let stage = try start.type(["Slash", "S", "A"], in: .init(count: 2))
        #expect(stage.quickStatus == "Quick Mode · No names to search · Delete to go back · Escape to close")
        stage.runtime.pageScrolled()
        stage.tap("V", "E")
        #expect(stage.quickStatus == "Quick Mode · Search save · Loading names…")
        // With its last two letters alone, the name would fit.
        try stage.controls.latest().find(.init(count: 2, names: ["Approve", "Cancel"]))
        #expect(stage.quickStatus.contains("Search save") && stage.labels.isEmpty)
    }

    // MARK: Before the names are known

    /// When the person types the name.
    enum SearchStart: CaseIterable {
        case beforeTheLabels, afterTheLabels

        /// Types these keys, and Quick Mode finds these controls before or after that.
        func type(_ keys: [String], in controls: ManualControlSearches.Controls) throws -> RuntimeStage {
            let stage = RuntimeStage(), search = try stage.beginQuickMode()
            if self == .afterTheLabels { try search.find(controls) }
            for key in keys { stage.tap(key) }
            if self == .beforeTheLabels { try search.find(controls) }
            return stage
        }
    }

    /// Delete has the label A. Without the search, A would choose it and Z would ask for a double click.
    @Test("A name can be typed at once. No letter of it is a label or clicks, whatever Quick Mode has found by then",
          arguments: SearchStart.allCases)
    func earlySearch(start: SearchStart) throws {
        let controls = ManualControlSearches.Controls(count: 2, names: ["Delete", "Azure"])
        let stage = try start.type(["Slash", "A", "Z"], in: controls)
        #expect(stage.labels == ["S"] && stage.chosenLabel == "S" && stage.quickStatus.contains("Search az"))
        #expect(stage.controls.checks.isEmpty)
        stage.tap("Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 275, y: 198)))
        stage.expectAtRest()
    }

    /// The search waits as long as Arpino looks for the front window. After that it is open.
    @Test("While the person types a name, Shift-Command-3 takes a picture of the screen, and 3 alone is text",
          arguments: [false, true])
    func pictureDuringASearch(windowIsKnown: Bool) throws {
        let stage = RuntimeStage(), modifiers: Set<KeyModifier> = [.shift, .command]
        stage.open(.quick)
        if windowIsKnown { try stage.windows.latest().find() }
        stage.tap("Slash")
        #expect(stage.press("3", modifiers) == .passThrough && stage.release("3", modifiers) == .passThrough)
        #expect(stage.press("3") == .consume && stage.release("3") == .consume)
        if !windowIsKnown { try stage.windows.latest().find() }
        #expect(stage.quickStatus == "Quick Mode · Search 3 · Loading names…")
    }

    @Test("A click key does nothing before the person can see what the search has found",
          arguments: ["Space", "Return"])
    func clickBeforeTheNames(key: String) throws {
        let controls = ManualControlSearches.Controls(count: 2, names: ["Delete", "Azure"])
        let stage = try SearchStart.beforeTheLabels.type(["Slash", "A", "Z", key], in: controls)
        #expect(stage.chosenLabel == "S" && stage.controls.checks.isEmpty)
        stage.tap(key)
        #expect(stage.controls.checks.count == 1)
    }

    @Test("While the names load, the overlay shows the text, and Delete goes back letter by letter to the labels")
    func textBeforeTheNames() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        let loading = stage.frame
        stage.tap("Slash")
        #expect(stage.quickStatus == "Quick Mode · Type a name without spaces · Loading names…")
        stage.tap("E", "X")
        #expect(stage.quickStatus == "Quick Mode · Search ex · Loading names…")
        stage.tap("Delete")
        #expect(stage.quickStatus == "Quick Mode · Search e · Loading names…")
        stage.tap("Delete", "Slash")
        #expect(stage.quickStatus == "Quick Mode · Type the whole name without spaces · Loading names…")
        stage.tap("E")
        #expect(stage.quickStatus == "Quick Mode · Exact name e · Loading names…")
        stage.tap("Delete", "Delete", "Delete")
        #expect(stage.frame?.quickMode == loading?.quickMode)
        try search.find(.named)
        #expect(stage.labels.count == 3 && stage.chosenLabel == nil && stage.controls.checks.isEmpty)
    }

    @Test("If the window has no controls in the end, the confirm key opens the grid, but only after the search",
          arguments: [true, false])
    func nothingFound(beginsBefore: Bool) throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        if beginsBefore { stage.tap("Slash", "A", "Z") }
        search.end(.empty)
        if !beginsBefore { stage.tap("Slash") }
        stage.advance(by: .milliseconds(450))
        stage.tap("A", "Return")
        #expect(stage.quickStatus == "Quick Mode · No controls found · Delete to go back · Escape to close")
        #expect(stage.windows.all.count == 1)
        stage.tap("Delete", "Return")
        #expect(stage.quickStatus.contains("No controls found · Return for the grid"))
        #expect(stage.windows.all.count == 1, "the rest of the word can come after the Delete")
        stage.advance(by: .milliseconds(400))
        stage.tap("Return")
        #expect(stage.windows.all.count == 2)
    }

    /// The window is still the same, so nobody has to wait. The page can show other controls in the next moment.
    @Test("After a search without names, a new one can begin at once, and its text counts for the next labels")
    func searchAfterASearchWithoutNames() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2))
        stage.tap("Slash", "S", "Delete", "Slash", "E", "X")
        #expect(stage.quickStatus.contains("No names to search"))
        stage.runtime.pageScrolled()
        try stage.controls.latest().find(.named)
        #expect(stage.quickStatus.contains("Search ex · ") && stage.chosenLabel == "D")
    }

    /// Slash is the first key of the grid here, so it is also a label.
    @Test("If the key of the search is a label, it chooses that label and searches nothing")
    func searchKeyIsALabel() throws {
        let rows = ["Slash S D F", "G H J K", "L Semicolon Q W", "E R T Y"]
        let stage = RuntimeStage(try .testing(["grid.keys": .array(rows.map(JSONValue.string))]))
        let search = try stage.beginQuickMode(), loading = stage.frame
        stage.tap("Slash")
        #expect(stage.frame == loading)
        try search.find(.named)
        stage.advance(by: .milliseconds(400))
        stage.tap("Slash")
        #expect(stage.chosenLabel == "/")
        // While the key of a click is down, a label means nothing. So Delete does not wait behind it.
        stage.press("Space")
        stage.tap("Slash", "Delete")
        stage.release("Space")
        #expect(stage.chosenLabel == "/" && stage.controls.checks.isEmpty)
    }
}

// Every test that changes the keyboard layout is in this suite, because the layout counts for the whole process.
extension KeyLegendTests {
    @Test("On a French keyboard, a search types what the keys print")
    func quickModeSearch() throws {
        try KeyLegend.french.whileInstalled {
            let stage = RuntimeStage()
            try stage.openQuickMode(.init(count: 3, names: ["Fermer", "Imprimer", "Annuler"]))
            // The key of the search stays in its place, and the status calls it what is printed there.
            #expect(stage.frame?.visibleStatusText == "= to search · Tab to choose an area")
            #expect(stage.labels.first == "Q")

            // M is printed on the key that has the semicolon on an American keyboard.
            stage.tap("Slash", "Semicolon")
            #expect(stage.quickStatus.contains("Search m") && stage.labels.count == 2)
            // The key of the American M prints a comma. It is no text, but the search keeps it.
            #expect(stage.press("M") == .consume && stage.release("M") == .consume)
            #expect(stage.quickStatus.contains("Search m") && stage.labels.count == 2)
            stage.tap("P", "Space")
            #expect(stage.controls.checks.map(\.control.labelText) == ["S"])
        }
    }

    @Test("On a French keyboard, a digit in a name needs Shift, as in every app")
    func digitsOfAFrenchKeyboard() throws {
        try KeyLegend.french.whileInstalled {
            let stage = RuntimeStage()
            try stage.openQuickMode(.init(count: 2, names: ["Étape 2", "Étapes"]))
            stage.tap("Slash", "E", "T", "Q", "P", "E")
            #expect(stage.quickStatus.contains("Search etape") && stage.chosenLabel == nil)
            stage.tap("2", with: [.shift])
            #expect(stage.quickStatus.contains("Search etape2") && stage.chosenLabel == "Q")
            stage.tap("Delete", "2")
            #expect(stage.quickStatus.contains("Search etapee"))
        }
    }

    @Test("A click key with a letter behind Option types that letter with Option, and clicks without it")
    func clickKeyWithALetterBehindOption() throws {
        try KeyLegend.withOption.whileInstalled {
            let stage = RuntimeStage(try .testing(["actions.click": "Quote"]))
            try stage.openQuickMode(.init(count: 2, names: ["Æble", "Cancel"]))
            stage.tap("Slash")
            stage.tap("Quote", with: [.option])
            #expect(stage.quickStatus.contains("Search ae · ' to click") && stage.chosenLabel == "A")
            stage.tap("Quote")
            #expect(stage.controls.checks.map(\.control.labelText) == ["A"])
        }
    }
}
