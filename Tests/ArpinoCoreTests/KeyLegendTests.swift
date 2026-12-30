@testable import ArpinoCore
import Testing

extension KeyLegend {
    /// `keys` has what the keys type alone and with Shift, as macOS gives it. All others type the same as on a US
    /// keyboard. With Option, only the keys in `option` type something.
    fileprivate static func make(_ keys: [String: String], option: [String: String]? = nil) -> KeyLegend {
        let letters = printableKeys.filter { $0.count == 1 && $0.allSatisfy(\.isLetter) }
        let capitals = Dictionary(uniqueKeysWithValues: letters.map { ($0, $0) })
        var typed: [Set<KeyModifier>: [String: String]] = [
            []: capitals.mapValues { $0.lowercased() }.merging(keys.mapValues { String($0.prefix(1)) }) { $1 },
            [.shift]: capitals.merging(keys.mapValues { String($0.suffix(1)) }) { $1 },
        ]
        typed[[.option]] = option
        return make(typed)
    }

    static let french = make([
        "A": "qQ", "Q": "aA", "W": "zZ", "Z": "wW", "Semicolon": "mM", "M": ",?", "Comma": ";.", "Period": ":/",
        "Slash": "=+", "Quote": "ù%", "LeftBracket": "^¨", "RightBracket": "$*", "Backslash": "`£", "Minus": ")°",
        "Equal": "-_", "Grave": "<>", "1": "&1", "2": "é2", "3": "\"3", "4": "'4", "5": "(5", "6": "§6", "7": "è7",
        "8": "!8", "9": "ç9", "0": "à0",
    ])

    static let german = make([
        "Y": "zZ", "Z": "yY", "Semicolon": "öÖ", "Quote": "äÄ", "LeftBracket": "üÜ", "RightBracket": "+*",
        "Backslash": "#'", "Minus": "ß?", "Equal": "´`", "Slash": "-_", "Grave": "<>",
    ])

    static let danish = make(["LeftBracket": "åÅ", "Semicolon": "æÆ", "Quote": "øØ"])

    /// A US keyboard, with three of its keys behind Option. Option-E gives an accent to the next letter.
    static let withOption = make([:], option: ["S": "ß", "E": "´", "Quote": "æ"])

    static let dvorak = make([
        "Q": "'\"", "W": ",<", "E": ".>", "R": "pP", "T": "yY", "Y": "fF", "U": "gG", "I": "cC", "O": "rR", "P": "lL",
        "LeftBracket": "/?", "RightBracket": "=+", "S": "oO", "D": "eE", "F": "uU", "G": "iI", "H": "dD", "J": "hH",
        "K": "tT", "L": "nN", "Semicolon": "sS", "Quote": "-_", "Z": ";:", "X": "qQ", "C": "jJ", "V": "kK", "B": "xX",
        "N": "bB", "Comma": "wW", "Period": "vV", "Slash": "zZ", "Minus": "[{", "Equal": "]}",
    ])

    /// The legend counts for the whole process. So every test that installs one is in `KeyLegendTests`.
    func whileInstalled(_ body: () throws -> Void) rethrows {
        KeyLegends.install(self)
        defer { KeyLegends.install(.unitedStates) }
        try body()
    }
}

@Suite("The names of the keys follow the keyboard layout", .serialized)
struct KeyLegendTests {
    // MARK: What a legend shows

    @Test("On a US keyboard, every key shows its own character")
    func unitedStates() {
        let legend = KeyLegend.unitedStates
        #expect(KeyLegends.current == legend)
        #expect(KeyLegend.printableKeys.count == 47)
        #expect(["A", "7", "Semicolon", "Grave", "Space"].map(legend.glyph(forKey:)) == ["A", "7", ";", "`", "Space"])
        #expect(KeyLegend.make(["A": "aA", "7": "7&", "Semicolon": ";:"]) == legend)
    }

    @Test("Another layout shows what its keys print, with capitals on the letter keys")
    func otherLayouts() {
        let keys = ["A", "Q", "W", "Z", "Semicolon", "M", "Slash", "2", "S", "Return"]
        #expect(keys.map(KeyLegend.french.glyph(forKey:)) == ["Q", "A", "Z", "W", "M", ",", "=", "é", "S", "Return"])
        let germanKeys = ["Y", "Z", "Semicolon", "Quote", "LeftBracket", "Minus", "Slash", "A"]
        #expect(germanKeys.map(KeyLegend.german.glyph(forKey:)) == ["Z", "Y", "Ö", "Ä", "Ü", "ß", "-", "A"])
        let turkish = KeyLegend.make(["I": "ıI", "Quote": "iİ", "Semicolon": "şŞ"])
        #expect(["I", "Quote", "Semicolon"].map(turkish.glyph(forKey:)) == ["I", "i", "Ş"])
        for legend in [KeyLegend.french, .german, turkish] {
            #expect(Set(KeyLegend.printableKeys.map(legend.glyph(forKey:))).count == 47)
        }
    }

    @Test("If two keys print the same, all keys keep their US names. A search still gets what the keys type",
          arguments: [("A", "bB", "b"), ("Semicolon", "aA", "a"), ("Quote", ";:", nil)] as [(String, String, String?)])
    func sameTextOnTwoKeys(key: String, characters: String, typed: String?) {
        let legend = KeyLegend.make([key: characters, "0": "đĐ"])
        #expect(KeyLegend.printableKeys.map(legend.glyph(forKey:))
            == KeyLegend.printableKeys.map(KeyLegend.unitedStates.glyph(forKey:)))
        #expect([key, "0", "Q"].map { legend.searchText(forKey: $0) } == [typed, "d", "q"])
    }

    @Test("A key that types nothing visible keeps its US name", arguments: [
        "", " ", "\u{A0}", "\u{2028}", "\u{7}", "\u{200D}", "\u{F8FF}", "\u{0378}", "ab",
        // Accents without a letter.
        "\u{0301}", "\u{093F}", "\u{20DD}",
    ])
    func nothingVisible(text: String) {
        let legend = KeyLegend.make([[]: ["A": "ä", "Q": text], [.shift]: ["A": "Ä", "Q": "!"]])
        #expect(["A", "Q"].map(legend.glyph(forKey:)) == ["Ä", "Q"] && legend.searchText(forKey: "Q") == "q")
        // Such a layout has no other text either.
        #expect(KeyLegend.make([[]: ["Q": text], [.shift]: ["Q": "!"]]) == .unitedStates)
    }

    // MARK: What a key types into a search

    @Test("A key types its plain letter or digit into a search. A letter such as ß counts as two")
    func searchTexts() {
        func texts(_ legend: KeyLegend, _ keys: String...) -> [String?] { keys.map { legend.searchText(forKey: $0) } }
        #expect(texts(.unitedStates, "A", "7", "Semicolon", "Space") == ["a", "7", nil, nil])
        #expect(texts(.french, "A", "Semicolon", "M", "2", "9", "1", "Escape")
            == ["q", "m", nil, "e", "c", nil, nil])
        #expect(texts(.german, "Semicolon", "Y", "Minus", "RightBracket") == ["o", "z", "ss", nil])
        #expect(texts(.danish, "LeftBracket", "Semicolon", "Quote") == ["a", "ae", "o"])
    }

    @Test("Shift and Option count in a search, as they do in every app")
    func searchTextsWithModifiers() {
        func texts(_ legend: KeyLegend, _ modifiers: Set<KeyModifier>, _ keys: String...) -> [String?] {
            keys.map { legend.searchText(forKey: $0, with: modifiers) }
        }
        #expect(texts(.unitedStates, [.shift], "A", "7", "Semicolon", "Space") == ["a", nil, nil, nil])
        // A French keyboard has the digits behind Shift.
        #expect(texts(.french, [.shift], "A", "Semicolon", "M", "2", "9", "Slash") == ["q", "m", nil, "2", "9", nil])
        #expect(texts(.german, [.shift], "Semicolon", "Y", "Minus", "7") == ["o", "z", nil, nil])

        #expect(texts(.withOption, [.option], "S", "E", "Quote", "A") == ["ss", nil, "ae", nil])
        #expect(texts(.withOption, [.option, .command], "S", "E", "Quote", "A") == ["ss", nil, "ae", nil])
        #expect(texts(.withOption, [.command, .control], "S", "E", "Quote", "A") == ["s", "e", nil, "a"])
        // Before the layout is known, Option changes nothing.
        #expect(texts(.unitedStates, [.option], "S", "E", "Quote", "A") == ["s", "e", nil, "a"])
    }

    @Test("The keypad types its digits into a search with every layout and every modifier", arguments: KeyLegend.levels)
    func keypad(modifiers: Set<KeyModifier>) {
        for legend in [KeyLegend.unitedStates, .french, .german, .danish, .dvorak, .withOption] {
            #expect((0...9).allSatisfy { legend.searchText(forKey: "Keypad\($0)", with: modifiers) == "\($0)" })
            #expect(legend.searchText(forKey: "KeypadDecimal", with: modifiers) == nil)
        }
    }

    @Test("A key that only some keyboards have types into a search too, but it has no name of the layout")
    func extraKeys() {
        let hungarian = KeyLegend.make(["Section": "0§", "0": "öÖ"])
        #expect(["Section", "0"].map(hungarian.glyph(forKey:)) == ["Section", "Ö"])
        #expect(["Section", "0", "Yen"].map { hungarian.searchText(forKey: $0) } == ["0", "o", nil])
    }

    @Test("A search takes all keys that type a letter or digit, here or on a US keyboard")
    func keysOfASearch() {
        let keypad = (0...9).map { "Keypad\($0)" }
        let lettersAndDigits = Set(KeyLegend.printableKeys.filter { $0.count == 1 } + keypad)
        let others = ["Space", "Return", "Escape", "Tab", "Delete", "PageUp", "ArrowLeft", "F1", "KeypadDecimal"]
        func keys(with modifiers: Set<KeyModifier> = []) -> Set<String> {
            Set((KeyLegend.printableKeys + keypad + others).filter {
                QuickModeSearch.belongsToSearch($0, with: modifiers)
            })
        }
        #expect(lettersAndDigits.count == 46 && keys() == lettersAndDigits)
        KeyLegend.french.whileInstalled {
            // "M" prints a comma. It types nothing, but no app gets it either.
            #expect(QuickModeSearch.text(forKey: "M", with: []) == nil)
            #expect(keys() == lettersAndDigits.union(["Semicolon", "Quote"]))
        }
        KeyLegend.german.whileInstalled {
            #expect(keys() == lettersAndDigits.union(["Semicolon", "Quote", "LeftBracket", "Minus"]))
        }
        KeyLegend.withOption.whileInstalled {
            #expect(keys() == lettersAndDigits && keys(with: [.option]) == lettersAndDigits.union(["Quote"]))
        }
        // On a German keyboard, this key types "ü", and a dot with Option.
        KeyLegend.make(["LeftBracket": "üÜ"], option: ["LeftBracket": "•"]).whileInstalled {
            #expect(QuickModeSearch.text(forKey: "LeftBracket", with: [.option]) == nil)
            #expect(keys(with: [.option]) == lettersAndDigits.union(["LeftBracket"]))
        }
    }

    @Test("A search by name finds what the keyboard types")
    func nameSearch() throws {
        try KeyLegend.french.whileInstalled {
            var state = try quickMode(names: ["Fermer", "Imprimer", "Annuler"])
            for key in ["Slash", "Semicolon"] { state = try #require(state.pressing(key)) }
            #expect(state.search?.text == "m")
            #expect(state.visibleHints.count == 2)
        }
        try KeyLegend.german.whileInstalled {
            var state = try quickMode(names: ["Schließen", "Schlüssel"])
            for key in ["Slash", "Minus"] { state = try #require(state.pressing(key)) }
            #expect(state.search?.text == "ss" && state.visibleHints.count == 2)
            state = try #require(state.pressing("E")?.pressing("N"))
            #expect(state.selectedHint?.searchName == "schliessen")
        }
    }

    /// Arpino does not know the front window yet, or a click on a checkbox is not done.
    @Test("A letter that needs Option counts in a search that waits too, and the app in front does not get it")
    func nameThatWaits() throws {
        // On this keyboard, Option and the key right of L and ";" type "æ".
        try KeyLegend.withOption.whileInstalled {
            func type(_ stage: RuntimeStage) {
                stage.tap("Slash")
                #expect(stage.press("Quote", [.option]) == .consume && stage.release("Quote", [.option]) == .consume)
            }
            var controls = ManualControlSearches.Controls(count: 2, names: ["Åben", "Kære"])
            let opening = RuntimeStage()
            opening.open(.quick)
            type(opening)
            try opening.windows.latest().find()
            try opening.controls.latest().find(controls)
            opening.settle()

            controls.roles = [.checkBox, .checkBox]
            let picking = RuntimeStage()
            try picking.openQuickMode(controls)
            picking.tap("B", "A", "Space")
            type(picking)
            try picking.confirmControl()
            for stage in [opening, picking] {
                #expect(stage.quickStatus.contains("Search ae · ") && stage.chosenLabel == "S")
            }
        }
    }

    /// Right after a change of the window, a letter can be meant for the old one. A second slash counts all the same.
    @Test("On Dvorak, a letter is in the place of the slash, and its second press is a letter like any other")
    func letterInThePlaceOfTheSlash() throws {
        try KeyLegend.dvorak.whileInstalled {
            let stage = RuntimeStage(), controls = ManualControlSearches.Controls(count: 2, names: ["Zoom", "Open"])
            try stage.openQuickMode(controls)
            try stage.windows.latest().reportChange()
            try stage.windows.latest().find()
            try stage.controls.latest().find(controls)
            stage.tap("Slash", "Slash", "S")
            #expect(stage.quickStatus.contains("Type a name without spaces"))
            stage.advance(by: .milliseconds(400))
            stage.tap("Slash", "S")
            #expect(stage.quickStatus.contains("Search zo") && stage.chosenLabel == "A")
        }
    }

    // MARK: Where the names show

    @Test("Installing a legend tells whether it is another one")
    func installing() {
        #expect(!KeyLegends.install(.unitedStates))
        #expect(KeyLegends.install(.french))
        #expect(!KeyLegends.install(.french))
        #expect(KeyLegends.install(.unitedStates))
    }

    @Test("The grid keeps its keys, and every text calls them what they print")
    func namesOnTheScreen() {
        let matrix = GridKeyMatrix.defaults, actions = ActionKeys.defaults
        #expect(matrix.labels.joined() == "ASDFGHJKL;QWERTY" && actions.name(of: .doubleClick) == "Z")
        KeyLegend.french.whileInstalled {
            #expect(matrix.labels.joined() == "QSDFGHJKLMAZERTY" && actions.name(of: .doubleClick) == "W")
            #expect(KeyLegends.name(of: "PageUp") == "Page Up" && KeyLegends.name(of: "Space") == "Space")
            #expect(KeyChord(physicalKey: "A", modifiers: [.command, .shift]).label == "⇧⌘Q")
            #expect(OverlayFreeMode.keyHint(for: .defaults) == "ZQSD to move · , ; to scroll · : = to scroll sideways"
                + " · J K L M for speed · Space R E A F for the buttons · G for the grid")
        }
        KeyLegend.german.whileInstalled {
            #expect(matrix.labels.joined() == "ASDFGHJKLÖQWERTZ" && actions.name(of: .doubleClick) == "Y")
        }
    }

    @Test("The shortcut that locks the Mac counts by its letter, and by the place of Q on a US keyboard")
    func lockingTheMac() {
        func locks(_ key: String) -> Bool { KeyEvent.down(key, [.control, .command]).isForMacOS }
        #expect(locks("Q") && !locks("A") && !locks("X"))
        KeyLegend.french.whileInstalled { #expect(locks("A") && locks("Q") && !locks("X")) }
        KeyLegend.dvorak.whileInstalled { #expect(locks("X") && locks("Q") && !locks("A")) }
        KeyLegend.make(["Q": "йЙ"]).whileInstalled { #expect(locks("Q") && !locks("A")) }
        // Two of these keys type an apostrophe, so all keys have their US names on the screen.
        KeyLegend.make(["A": "qQ", "Q": "aA", "Semicolon": "''"]).whileInstalled {
            #expect(KeyLegends.name(of: "A") == "A" && locks("A") && locks("Q") && !locks("X"))
        }
    }

    /// The settings file names keys by their place on a US keyboard. So a shortcut can get these keys when the person
    /// changes the layout.
    @Test("If a shortcut has the keys that lock the Mac on this layout, they lock it, whatever is open",
          arguments: ["shortcuts.grid", "shortcuts.quickMode", "shortcuts.freeMode"] as [SettingsPlace])
    func shortcutThatLocksTheMac(place: SettingsPlace) throws {
        let settings = try RuntimeSettings.testing([place: "control+command+A"])
        func routings() throws -> Set<KeyRouting> {
            let kernels = try [.ready(settings)] + ModeChangeTests.modes.map { try .withOpen($0, settings) }
                as [SafetyKernel]
            return Set(kernels.map { $0.press("A", [.control, .command]).routing })
        }
        #expect(try routings() == [.consume])
        try KeyLegend.french.whileInstalled {
            let inFrench = try routings()
            #expect(inFrench == [.passThrough])
        }
    }

    /// macOS can hide that a key came up, see `HiddenButtonReleaseTests`. The next press of this key can be the one
    /// that locks the Mac, and the person may go away without a look at the screen.
    @Test("If the last release of its letter was hidden, the shortcut still locks the Mac, and the button comes up",
          arguments: [
              ("Q", [:]),
              ("Q", [
                  "drag.key": "Q", "freeMode.keys.backButton": "N",
                  "grid.keys": ["A S D F", "G H J K", "L Semicolon I W", "E R T Y"],
              ]),
              ("A", ["freeMode.keys.backButton": "A", "freeMode.keys.left": "N",
                     "shortcuts.quickMode": "control+command+A"]),
          ] as [(String, [SettingsPlace: JSONValue])])
    func hiddenReleaseBeforeLocking(key: String, changes: [SettingsPlace: JSONValue]) throws {
        let settings = try RuntimeSettings.testing(changes)
        (key == "A" ? KeyLegend.french : .unitedStates).whileInstalled {
            let stage = RuntimeStage(settings)
            stage.openFreeMode()
            stage.press(key)
            if settings.dragControl?.key == key {
                stage.release(key)
                stage.press(key)
            }
            #expect(stage.pointer.heldButtons.count == 1)
            stage.hideRelease(of: key)
            #expect(stage.press(key, [.control, .command]) == .passThrough)
            #expect(stage.release(key, [.control, .command]) == .passThrough)
            #expect(stage.pointer.events.last?.isCleanup == true)
            stage.expectAtRest()
        }
    }

    @Test("No text tells anybody to press a shortcut that locks the Mac")
    func instructionThatLocksTheMac() throws {
        let settings = try RuntimeSettings.testing(["shortcuts.grid": "control+command+A"])
        let shortcut = settings.shortcuts.grid
        func hint() -> String? {
            let stage = RuntimeStage(settings)
            stage.openGrid()
            return stage.frame?.scopeToggleHint
        }
        #expect(!shortcut.locksTheScreen && shortcut.instruction == "Press ⌃⌘A")
        #expect(hint() == "Press ⌃⌘A again for the front window")
        KeyLegend.french.whileInstalled {
            #expect(shortcut.locksTheScreen && shortcut.instruction == nil && shortcut.label == "⌃⌘Q")
            #expect(hint() == nil)
        }
    }

    @Test("Quick Mode's labels show what the keys print, and count by the place of the key")
    func quickModeLabels() throws {
        #expect(try quickMode().catalog.hints.map(\.labelText) == ["A", "S", "D"])
        try KeyLegend.french.whileInstalled {
            let state = try quickMode()
            #expect(state.catalog.hints.map(\.labelText) == ["Q", "S", "D"])
            #expect(state.catalog.hints.map(\.labelTokens) == [["A"], ["S"], ["D"]])
            let typed = try #require(state.pressing("A"))
            #expect(typed.selectedHint?.labelTokens == ["A"] && typed.typedText == "Q")
        }
    }

    /// Without π in the names, "π" would select "π2" here.
    @Test("A sign that the keyboard types with Option is a name like any other")
    func nameThatOptionTypes() throws {
        let names = ["π", "π2", "Open"], greek = KeyLegend.make([[.option]: ["P": "π"], []: ["A": "a"]])
        try greek.whileInstalled {
            let labels = try quickMode(names: names), begun = try #require(labels.pressing("Slash"))
            #expect(begun.visibleHints.count == 3)
            for search in [begun, try #require(begun.pressing("Slash"))] {
                let typed = try #require(search.pressing("P", with: [.option]))
                #expect(typed.selectedHint?.searchName == "π")
            }
        }
        // On this keyboard, no key types it.
        #expect(try quickMode(names: names).pressing("Slash")?.visibleHints.map(\.searchName) == ["π2", "open"])
    }

    /// Quick Mode with three buttons.
    private func quickMode(names: [String] = []) throws -> QuickModeTypingState {
        let buttons = (0..<3).map { index in
            TargetCandidate(token: TargetCandidateToken(requestGeneration: 1, ordinal: UInt32(index)), role: .button,
                            frame: DesktopRect(x: Double(index) * 100, y: 0, width: 80, height: 30))
        }
        return try QuickModeTypingState.begin(QuickModeCatalogRequest(
            sessionGeneration: 1, requestGeneration: 1, scope: DesktopRect(x: 0, y: 0, width: 1_000, height: 800),
            candidates: buttons, names: Dictionary(uniqueKeysWithValues: zip(buttons.map(\.token), names)))).get()
    }
}
