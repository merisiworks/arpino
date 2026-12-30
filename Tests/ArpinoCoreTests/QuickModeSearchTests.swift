@testable import ArpinoCore
import Foundation
import Testing

/// The search for a control by its name.
struct QuickModeSearchTests {
    /// What a search has found, with the name of the control.
    enum FoundName: Equatable {
        case control(String), undecided, sameName, uncertain, withoutLabel, nothing

        init(_ result: QuickModeSearchResult) {
            self = switch result {
            case .control(let hint): .control(hint.searchName ?? "")
            case .undecided: .undecided
            case .sameName: .sameName
            case .uncertain: .uncertain
            case .withoutLabel: .withoutLabel
            case .nothing: .nothing
            }
        }

        var name: String? { if case .control(let name) = self { name } else { nil } }
    }

    /// Answers yes this many times, and then no.
    private final class LimitedPermission: @unchecked Sendable {
        private let lock = NSLock()
        private var remaining: Int
        private(set) var questions = 0

        init(_ count: Int) { remaining = count }

        func ask() -> Bool {
            lock.withLock {
                questions += 1
                remaining -= 1
                return remaining >= 0
            }
        }
    }

    /// Buttons with these names. Nil stands for a name that the app has not told in time.
    private func state(_ names: [String?], isComplete: Bool = true) throws -> QuickModeTypingState {
        try QuickModeTypingState.begin(quickRequest(named: names, isComplete: isComplete)).get()
    }

    // MARK: What a search finds

    @Test("Case, spaces, accents and punctuation do not count in a name", arguments: [
        ("Save As…", "saveas"), ("  Démarrer ", "demarrer"), ("Zoom 100 %", "zoom100"), ("Don\u{2BC}t", "dont"),
        ("a\u{20DD}", "a"), ("Arpino™", "arpino"), ("⌘", ""),
        // These letters have no accent, but few keyboards have them.
        ("Straße", "strasse"), ("Smørrebrød", "smorrebrod"), ("Æble", "aeble"), ("Cœur", "coeur"), ("Łódź", "lodz"),
        ("Đà Nẵng", "danang"), ("Þórður", "thordur"), ("Ħamrun", "hamrun"), ("Máŋŋodat", "mannodat"),
        ("Ŧ", "t"), ("Işık", "isik"), ("İptal", "iptal"), ("1ª página, nº 2", "1apaginano2"),
        // Japanese apps can have Latin letters as wide as their own.
        ("ＵＲＬを開く", "urlを開く"),
        // A digit is a digit at every height and in every script.
        ("10 m²", "10m2"), ("H₂O", "h2o"), ("٣", "3"), ("①", "1"),
        // Nobody can type these, but they belong to the name.
        ("Wi-Fiを切断", "wifiを切断"), ("Сохранить", "сохранить"), ("Zoom ½", "zoom½"), ("Teil Ⅳ", "teilⅳ"),
    ])
    func foldedNames(name: String, text: String) { #expect(QuickModeSearch.fold(name) == text) }

    @Test("Only a letter or a digit adds text to a search. With Shift, a 7 is a sign, but not that of the keypad")
    func searchKeys() {
        let keys = ["A", "7", "Keypad7", "Space", "Semicolon"]
        #expect(keys.map { QuickModeSearch.text(forKey: $0, with: []) } == ["a", "7", "7", nil, nil])
        #expect(keys.map { QuickModeSearch.text(forKey: $0, with: [.shift]) } == ["a", nil, "7", nil, nil])
    }

    @Test("Arpino never reads the name of a field, a row, a menu item or a slider")
    func namedControls() {
        // Their names can be content, such as a text that a person wrote.
        #expect(QuickModeSearch.namedRoles == [.button, .checkBox, .radioButton, .link, .popUpButton, .menuButton])
    }

    @Test("A search selects a control if it is the only one that fits")
    func onlyMatch() throws {
        let labels = try state(["Save As…", "Save a Copy", "Cancel"])
        #expect(labels.searchIsAvailable)
        let started = try labels.pressing(["Slash"])
        #expect(started.search == QuickModeNameSearch())
        #expect(started.visibleHints.count == 3 && started.selectedHint == nil)

        let two = try started.pressing(["S", "A", "V", "E", "A"])
        #expect(two.search?.text == "savea")
        #expect(two.visibleHints.count == 2 && two.selectedHint == nil)
        #expect(try two.pressing(["S"]).selectedHint?.searchName == "saveas")
    }

    @Test("Without the rule for exact names, nobody could select a control whose name begins the name of another one")
    func exactName() throws {
        let search = try state(["Save As…", "Save", "Don't Save"]).pressing(["Slash", "S", "A", "V"])
        #expect(search.selectedHint == nil)
        let exact = try search.pressing(["E"])
        #expect(exact.visibleHints.count == 3, "the others stay, because the name can go on")
        #expect(exact.selectedHint?.searchName == "save")
        #expect(try exact.pressing(["A"]).selectedHint?.searchName == "saveas")

        let twice = try state(["Save", "Save", "Save As…"]).pressing(["Slash", "S", "A", "V", "E"])
        #expect(twice.selectedHint == nil && twice.visibleHints.count == 3)
    }

    @Test("After a second slash, only a control with exactly this name is selected, also if it is the only one left")
    func wholeName() throws {
        let labels = try state(["Save As…", "Don't Save"])
        let search = try labels.pressing(["Slash", "Slash"])
        #expect(search.search == QuickModeNameSearch(isExact: true) && search.pressing("Slash") == nil)
        let part = try search.pressing(["S", "A", "V", "E", "A"])
        #expect(part.visibleHints.count == 1 && part.selectedHint == nil)
        #expect(try part.pressing(["S"]).selectedHint?.searchName == "saveas")
        // Between two letters, a slash means nothing.
        #expect(part.pressing("Slash") == nil)

        // Delete takes back the letters, then the second slash, and then the first one.
        let empty = try part.pressing(Array(repeating: "Delete", count: 5))
        #expect(empty == search)
        #expect(try empty.pressing(["Delete"]) == labels.pressing(["Slash"]))
        #expect(try empty.pressing(["Delete", "Delete"]) == labels)
    }

    /// Another control can be the one that the person means, or have the same name.
    @Test("As long as a name is unknown, a part of a name is not enough. After a second slash nothing is certain",
          arguments: [true, false])
    func unknownName(isKnownControl: Bool) throws {
        let names = isKnownControl ? ["Save As…", nil, "Open"] : ["Save As…", "Open"]
        let labels = try state(names, isComplete: isKnownControl)
        let part = try labels.pressing(["Slash", "S", "A", "V", "E"])
        #expect(part.visibleHints.count == 1 && part.selectedHint == nil)
        #expect(try part.pressing(["A", "S"]).selectedHint?.searchName == "saveas")

        let whole = try labels.pressing(["Slash", "Slash", "O", "P", "E", "N"])
        #expect(whole.visibleHints.count == 1 && whole.selectedHint == nil)
        #expect(whole.result(of: try #require(whole.search)) == .uncertain)
    }

    @Test("A control without a place for its label still counts, but it cannot be selected")
    func controlWithoutLabel() throws {
        func type(_ keys: [String], in names: [String]) throws -> (QuickModeTypingState, QuickModeSearchResult) {
            // The last one has no label.
            let all = try state(names), last = try #require(all.catalog.hints.last)
            let labels = all.withoutLabels(for: [last.candidate.token])
            #expect(labels.catalog.hintsWithoutPlace == [last] && labels.catalog.hints.count == names.count - 1)
            let search = try labels.pressing(["Slash"] + keys)
            #expect(!search.visibleHints.contains(last))
            return (search, search.result(of: try #require(search.search)))
        }
        for exact in [[], ["Slash"]] {
            let save = exact + ["S", "A", "V", "E"]
            #expect(try type(save, in: ["Save", "Save"]).1 == .sameName)
            #expect(try type(save, in: ["Save As…", "Save"]).1 == .withoutLabel)
            // Every name is known, so the control with a label is certain.
            let (search, result) = try type(save, in: ["Save", "Save As…"])
            #expect(result.control?.searchName == "save" && search.selectedHint == result.control)
        }
        let part = ["S", "A", "V"]
        #expect(try type(part, in: ["Save", "Save As…"]).1 == .undecided)
        #expect(try type(part, in: ["Cancel", "Save"]).1 == .withoutLabel)
        #expect(try type(["Slash"] + part, in: ["Cancel", "Save"]).1 == .undecided)
        #expect(try type(["X"], in: ["Cancel", "Save"]).1 == .nothing)
    }

    /// Arpino has not asked the app whether a click on the card would really go to the button in it.
    @Test("The name of a card around a button counts, except if the button fits as well", arguments: [
        ("save", ["Save", "Export"], .sameName), ("//save", ["Save", "Export"], .sameName),
        ("save", ["Save as a file", "Export"], .control("save")), ("sav", ["Save", "Export"], .undecided),
        ("exp", ["Save", "Export this file"], .control("export")),
        ("//export", ["Export", "Export"], .control("export")),
        ("file", ["Export this file"], .withoutLabel), ("//exportthisfile", ["Export this file"], .withoutLabel),
        // The button only holds the text, and the card has exactly that name.
        ("//ex", ["Ex"], .withoutLabel), ("ex", ["Ex"], .withoutLabel),
        ("x", ["Card", "保存"], .control("export")), ("card", ["Card", "Card"], .withoutLabel),
    ] as [(String, [String], FoundName)])
    func nameOfACard(typed: String, cards: [String], result: FoundName) throws {
        let buttons = quickButtons(2)
        let labels = try QuickModeTypingState.begin(QuickModeCatalogRequest(
            sessionGeneration: 1, requestGeneration: quickGeneration, scope: quickScope, candidates: buttons,
            names: [buttons[0].token: "Save", buttons[1].token: "Export"],
            outerNames: [buttons[1].token: cards])).get()
        let keys = (typed.hasPrefix("/") ? "" : "/") + typed
        let search = try labels.pressing(keys.map { $0 == "/" ? "Slash" : $0.uppercased() })
        #expect(FoundName(search.result(of: try #require(search.search))) == result)
        #expect(search.selectedHint?.searchName == result.name)
    }

    @Test("A search without text selects nothing, also if there is only one control")
    func emptySearch() throws {
        let started = try state(["Open"]).pressing(["Slash"])
        #expect(started.visibleHints.count == 1)
        #expect(started.selectedHint == nil)
    }

    @Test("Text that fits no name stays, and nothing is selected until Delete has taken it back")
    func noMatch() throws {
        let save = try state(["Save"]).pressing(["Slash", "S", "A", "V", "E"])
        #expect(save.selectedHint?.searchName == "save")
        #expect(save.pressing("Comma") == nil)
        let saveAs = try save.pressing(["A", "S"])
        let saveA = try saveAs.pressing(["Delete"])
        #expect(saveAs.search?.text == "saveas" && saveA.search?.text == "savea")
        for wrong in [saveAs, saveA] {
            #expect(!wrong.invalidLabel && wrong.typedTokens.isEmpty)
            #expect(wrong.visibleHints.isEmpty && wrong.selectedHint == nil)
        }
        #expect(saveA.pressing("Delete") == save)
    }

    /// Two headlines can differ only at their end.
    @Test("The text can be as long as a long name, and the status shows its end")
    func longText() throws {
        let start = String(repeating: "a", count: 300)
        let search = try state([start + "b", start + "c"]).pressing(["Slash"] + Array(repeating: "A", count: 300))
        #expect(search.visibleHints.count == 2 && search.selectedHint == nil)
        let whole = try search.pressing(["C"])
        #expect(whole.selectedHint?.searchName == start + "c")
        #expect(whole.search?.shownText == "…" + String(repeating: "a", count: 22) + "c")
        #expect(QuickModeNameSearch(text: String(repeating: "a", count: 24)).shownText.first == "a")
    }

    @Test("Delete without text goes back to the labels")
    func leavingASearch() throws {
        let labels = try state(["Open", "Share"])
        let search = try labels.pressing(["Slash", "S"])
        #expect(try search.pressing(["Delete"]).search?.text == "")
        #expect(try search.pressing(["Delete", "Delete"]) == labels)
    }

    /// If its key did nothing then, the letters after it would be labels. The next controls can have names, so the text
    /// is for them.
    @Test("A search without any name finds nothing, but it keeps the text. The first Delete ends it")
    func searchWithoutNames() throws {
        let labels = try quickState(quickButtons(3))
        #expect(!labels.searchIsAvailable)
        let search = try labels.pressing(["A", "Slash"])
        #expect(search.search == QuickModeNameSearch() && search.visibleHints.isEmpty && search.selectedHint == nil)
        #expect(search.pressing("Space") == nil && search.pressing("Delete") == labels)
        let withText = try search.pressing(["Slash", "S", "A"])
        #expect(withText.search == QuickModeNameSearch(text: "sa", isExact: true))
        #expect(withText.visibleHints.isEmpty && withText.selectedHint == nil)
        #expect(withText.pressing("Delete") == labels)

        // The text can also come before the controls.
        let typed = QuickModeNameSearch(text: "save", isExact: true)
        #expect(try state(["Save"]).searching(for: typed).selectedHint?.searchName == "save")
        #expect(labels.searching(for: typed).search == typed)
        #expect(labels.searching(for: typed).pressing("Delete") == labels)
    }

    @Test("A control never fits if nobody can type a part of its name")
    func nameWithoutLatinLetters() throws {
        #expect(try state(["Open", "", "⌘", "保存"]).pressing(["Slash"]).visibleHints.count == 1)
        #expect(try !state(["保存"]).searchIsAvailable)
    }

    @Test("What nobody can type belongs to the name all the same, so the part before it is not the whole name")
    func partInAnotherScript() throws {
        let wifi = ["W", "I", "F", "I"], names = ["Wi-Fiを切断", "Open"]
        #expect(try state(names).pressing(["Slash"] + wifi).selectedHint?.searchName == "wifiを切断")
        #expect(try state(names).pressing(["Slash", "Slash"] + wifi).selectedHint == nil)
        #expect(try state(names + ["Wi-Fi"]).pressing(["Slash", "Slash"] + wifi).selectedHint?.searchName == "wifi")
    }

    @Test("If the labels use the key of the search, it is a label, and there is no search")
    func searchKeyIsALabel() throws {
        let slashIsALabel = try QuickModeTypingState.begin(
            quickRequest(named: ["Open", "Share"]), alphabet: .init(keys: ["A", "Slash"])).get()
        #expect(!slashIsALabel.searchIsAvailable)
        let typed = try slashIsALabel.pressing(["Slash"])
        #expect(typed.search == nil && typed.selectedHint?.searchName == "share")
    }

    @Test("Once the person has asked for a click, the control is selected by its label, so nobody needs its name")
    func selectedByItsLabel() throws {
        let names = ["Save"] + Array(repeating: "Other", count: 15) + ["Export"], isPermitted = Locked(true)
        for (key, label) in [("S", ["A"]), ("X", ["Y", "S"])] {
            isPermitted.value = true
            let labels = try QuickModeTypingState.begin(
                quickRequest(named: names), nameGuard: .init { isPermitted.value }).get()
            let selected = try labels.pressing(["Slash", key])
            let hint = try #require(selected.selectedHint)
            #expect(hint.labelTokens == label)
            let byLabel = selected.selectingByLabel(hint)
            isPermitted.value = false
            #expect(byLabel.selectedHint == hint && byLabel.search == nil && byLabel.typedTokens == label)
            #expect(selected.selectedHint == nil)
        }
    }

    // MARK: Whether the names may be used

    @Test("If one name may not be used, no name is used from then on")
    func refusedNames() throws {
        let request = quickRequest(named: ["Cancel", "Save", "Export", "Share"])

        // The refusal comes with the third name, while the controls get their labels.
        let early = LimitedPermission(2), observed = Collector<Void>()
        try QuickModeSearch.$nameUseObserver.withValue({ observed.append(()) }) {
            _ = try QuickModeTypingState.begin(request, nameGuard: .init { early.ask() }).get()
        }
        #expect(observed.values.count == 2)

        // The refusal comes with the second comparison of a search.
        let late = LimitedPermission(4 + 1)
        let nameGuard = QuickModeNameGuard { late.ask() }
        let search = try QuickModeTypingState.begin(request, nameGuard: nameGuard).get().pressing(["Slash"])
        #expect(search.visibleHints.isEmpty && search.selectedHint == nil)
        // It is final. macOS is not even asked again.
        let questions = late.questions
        #expect(!nameGuard.permits() && nameGuard.hasRefused)
        #expect(search.visibleHints.isEmpty)
        #expect(late.questions == questions)
    }

    @Test("If the names may not be used anymore, the next key changes nothing, and the control is not selected anymore")
    func refusalWhileTyping() throws {
        // Once for the label, once for the typed letter, and once to read the selected control.
        let permission = LimitedPermission(3)
        let nameGuard = QuickModeNameGuard { permission.ask() }
        let labels = try QuickModeTypingState.begin(quickRequest(named: ["Save"]), nameGuard: nameGuard).get()
        let selected = try labels.pressing(["Slash", "S"])
        #expect(selected.selectedHint?.searchName == "save")
        #expect(selected.pressing("Z") == nil)
        #expect(nameGuard.hasRefused)
        #expect(selected.visibleHints.isEmpty && selected.selectedHint == nil)
    }

    @Test("A refusal also counts for a caller that asked before it and got its answer later")
    func refusalDuringAnotherQuestion() {
        final class Platform: @unchecked Sendable {
            private let lock = NSLock()
            private var questions = 0
            let firstHasAsked = DispatchSemaphore(value: 0)
            let firstMayContinue = DispatchSemaphore(value: 0)

            func ask() -> Bool {
                let question = lock.withLock { questions += 1; return questions }
                guard question == 1 else { return false }
                firstHasAsked.signal()
                firstMayContinue.wait()
                return true
            }
        }
        final class Answer: @unchecked Sendable { var value: Bool? }
        let platform = Platform(), first = Answer(), firstIsDone = DispatchSemaphore(value: 0)
        let nameGuard = QuickModeNameGuard { platform.ask() }
        Thread.detachNewThread {
            first.value = nameGuard.permits()
            firstIsDone.signal()
        }
        platform.firstHasAsked.wait()
        #expect(!nameGuard.permits())
        platform.firstMayContinue.signal()
        firstIsDone.wait()
        #expect(first.value == false)
    }
}
