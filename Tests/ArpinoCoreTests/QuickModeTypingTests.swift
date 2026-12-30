@testable import ArpinoCore
import Testing

/// What the typed keys of a label select.
struct QuickModeTypingTests {
    @Test("Typing leaves the labels that begin with the typed keys, and only a whole label selects a control")
    func typingALabel() throws {
        let state = try quickState(quickButtons(40))
        #expect(state.visibleHints.count == 40)
        #expect(state.selectedHint == nil)

        let short = try state.pressing(["S"])
        #expect(short.visibleHints == [state.catalog.hints[1]])
        #expect(short.selectedHint == state.catalog.hints[1])

        let begun = try state.pressing(["T"])
        #expect(begun.visibleLabels == ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "Q", "W", "E", "R", "T", "Y"]
            .map { "T" + $0 })
        #expect(begun.selectedHint == nil)
        #expect(!begun.invalidLabel)
        #expect(begun.typedText == "T")

        let whole = try begun.pressing(["Semicolon"])
        #expect(whole.typedText == "T;")
        #expect(whole.selectedHint?.labelText == "T;")
        #expect(whole.selectedHint?.candidate.token.ordinal == 23)
        #expect(whole.visibleHints.count == 1)
    }

    @Test("After a click on a checkbox, the same labels are typed again from the start")
    func nextLabel() throws {
        let state = try quickState(quickButtons(20))
        #expect(try state.pressing(["Y", "S"]).readyForNextLabel() == state)
        #expect(try state.pressing(["Y", "S", "A"]).readyForNextLabel() == state)
    }

    @Test("A key that begins no label hides all labels, and Delete brings the state before it back")
    func wrongKey() throws {
        let two = try quickState(quickButtons(2)), twenty = try quickState(quickButtons(20))
        let begun = try twenty.pressing(["Y"])
        #expect(begun.visibleLabels == ["YA", "YS", "YD", "YF", "YG"])
        for (state, key) in [(two, "D"), (begun, "H"), (try twenty.pressing(["A"]), "F"),
                             (try twenty.pressing(["Y", "F"]), "A")] {
            let wrong = try state.pressing([key])
            #expect(wrong.invalidLabel && wrong.visibleHints.isEmpty)
            #expect(wrong.selectedHint == nil)
            #expect(wrong.pressing("Delete") == state)
        }
    }

    @Test("Other keys do nothing", arguments: ["Z", "a", ";", "Space", "Escape", "Comma"])
    func keysThatAreNotInTheLabels(key: String) throws {
        let state = try quickState(quickButtons(20))
        #expect(state.pressing(key) == nil)
        #expect(try state.pressing(["Y"]).pressing(key) == nil)
    }

    @Test("Delete takes back one key and the selection that it made")
    func deleting() throws {
        let state = try quickState(quickButtons(20))
        #expect(state.pressing("Delete") == nil)
        let selected = try state.pressing(["Y", "D"])
        #expect(selected.selectedHint != nil)
        let begun = try selected.pressing(["Delete"])
        #expect(begun.typedTokens == ["Y"])
        #expect(begun.selectedHint == nil)
        #expect(begun.visibleHints.count == 5)
        #expect(begun.pressing("Delete") == state)
    }

    @Test("Keys after a whole label select nothing until Delete has taken each of them back")
    func tooManyKeys() throws {
        let request = quickRequest(named: Array(repeating: "Save", count: 17))
        let state = try QuickModeTypingState.begin(request).get()
        let whole = try state.pressing(["Y", "S"])
        #expect(whole.selectedHint?.candidate.token.ordinal == 16)
        let tooLong = try whole.pressing(["A", "S", "D"])
        #expect(tooLong.typedTokens == ["Y", "S"])
        #expect(tooLong.invalidLabel && tooLong.selectedHint == nil)

        let oneTooMany = try tooLong.pressing(["Delete", "Delete"])
        #expect(oneTooMany.invalidLabel && oneTooMany.visibleHints.isEmpty)
        #expect(oneTooMany.pressing("Delete") == whole)

        // A search begins without these keys.
        let search = try tooLong.pressing(["Slash"])
        #expect(search.search == QuickModeNameSearch() && !search.invalidLabel)
        #expect(search.visibleHints.count == 17)
        #expect(search.pressing("Delete") == state)
    }
}
