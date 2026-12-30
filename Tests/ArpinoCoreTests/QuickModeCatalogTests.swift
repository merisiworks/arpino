@testable import ArpinoCore
import Testing

/// Which label each control of a window gets.
struct QuickModeCatalogTests {
    // MARK: The labels

    @Test("Up to 16 controls get one key each, and more controls make only the last keys begin longer labels")
    func shortLabels() throws {
        #expect(try quickCatalog(quickButtons(1)).hints.map(\.labelText) == ["A"])

        let sixteen = try quickCatalog(quickButtons(16)).hints
        #expect(sixteen.map(\.labelText) == [
            "A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "Q", "W", "E", "R", "T", "Y",
        ])
        #expect(sixteen[9].labelTokens == ["Semicolon"])

        let seventeen = try quickCatalog(quickButtons(17)).hints
        #expect(seventeen.map(\.labelText) == sixteen.prefix(15).map(\.labelText) + ["YA", "YS"])
        #expect(seventeen.suffix(2).map(\.labelTokens) == [["Y", "A"], ["Y", "S"]])

        let full = try quickCatalog(quickButtons(256)).hints
        #expect(full[0].labelText == "AA" && full.last?.labelText == "YY")
        #expect(full.allSatisfy { $0.labelTokens.count == 2 })
        #expect(Set(full.map(\.labelTokens)).count == 256)
        #expect(Set(full.map(\.labelText)).count == 256)
    }

    @Test("With other keys the labels are as short as possible, and each one selects exactly its control",
          arguments: [2, 4, 16])
    func labelsWithOtherKeys(keyCount: Int) throws {
        let keys = Array(["Slash", "Semicolon", "9", "L", "K", "J", "H", "G",
                          "F", "D", "S", "A", "Y", "T", "R", "E"].prefix(keyCount))
        let capacity = min(keyCount * keyCount, QuickModeCatalog.maximumCandidateCount)
        for count in Set([keyCount, keyCount + 1, 2 * keyCount - 1, 2 * keyCount, capacity - 1, capacity]) {
            let state = try quickState(quickButtons(count), keys: keys)
            let hints = state.catalog.hints
            #expect(hints.count == count)
            #expect(Set(hints.map(\.labelTokens)).count == count)
            let short = hints.filter { $0.labelTokens.count == 1 }
            let long = hints.filter { $0.labelTokens.count == 2 }
            let firstKeys = Set(long.map { $0.labelTokens[0] })
            #expect(short.count + long.count == count)
            #expect(short.map(\.labelTokens) == keys.prefix(short.count).map { [$0] })
            #expect(firstKeys == Set(keys.dropFirst(short.count)))
            // With one more short label there would be too few labels.
            if !firstKeys.isEmpty { #expect(short.count + 1 + (firstKeys.count - 1) * keyCount < count) }
            for hint in hints {
                let typed = try state.pressing(hint.labelTokens)
                #expect(typed.selectedHint == hint)
                #expect(typed.visibleHints == [hint])
                #expect(!typed.invalidLabel)
            }
        }
    }

    @Test("If two keys are not enough for a label, there are no labels")
    func tooManyControlsForTheKeys() throws {
        let four = try quickCatalog(quickButtons(4), keys: ["A", "S"])
        #expect(four.hints.map(\.labelText) == ["AA", "AS", "SA", "SS"])
        #expect(QuickModeTypingState.begin(quickRequest(quickButtons(5)), alphabet: .init(keys: ["A", "S"]))
            == .failure(.tooManyControls))
        #expect(QuickModeTypingState.begin(quickRequest(quickButtons(257))) == .failure(.tooManyControls))
    }

    @Test("Without controls there are no labels, and no key does anything")
    func noControls() throws {
        let state = try quickState([])
        #expect(state.catalog.hints.isEmpty)
        #expect(state.visibleHints.isEmpty)
        #expect(!state.invalidLabel)
        #expect(state.pressing("A") == nil)
    }

    @Test("Labels follow the order of the search, and each one keeps the point and the visible part of its control")
    func orderOfTheSearch() throws {
        let lower = quickButton(2, .init(x: 10, y: 100, width: 40, height: 20))
        let atTheEdge = TargetCandidate(
            token: .init(requestGeneration: quickGeneration, ordinal: 5), role: .link,
            frame: .init(x: 980, y: 10, width: 60, height: 20), point: .init(x: 990, y: 20))
        let hints = try quickCatalog([lower, atTheEdge]).hints
        #expect(hints.map(\.candidate) == [lower, atTheEdge] && hints.map(\.labelText) == ["A", "S"])
        #expect(hints.map(\.advisoryActionPoint) == [.init(x: 30, y: 110), .init(x: 990, y: 20)])
        #expect(hints.map(\.visibleFrame) == [lower.frame, .init(x: 980, y: 10, width: 20, height: 20)])
    }

    // MARK: What a catalog says

    @Test("A catalog says whether every control of the window has a label", arguments: [true, false])
    func allLabels(isComplete: Bool) throws {
        let request = quickRequest(quickButtons(2), isComplete: isComplete)
        #expect(try QuickModeTypingState.begin(request).get().catalog.hasAllLabels == isComplete)
    }

    // MARK: Wrong requests

    @Test("If one control makes no sense, there are no labels at all", arguments: [
        DesktopRect(x: .nan, y: 0, width: 20, height: 20), DesktopRect(x: 10, y: 10, width: 0, height: 20),
        DesktopRect(x: 2_000, y: 10, width: 40, height: 20), DesktopRect(x: 970, y: 10, width: 80, height: 20),
    ])
    func wrongControl(frame: DesktopRect) {
        // The last frame begins in the window, but its middle does not lie there.
        let request = quickRequest(quickButtons(3) + [quickButton(9, frame)])
        #expect(QuickModeTypingState.begin(request) == .failure(.wrongControl))
    }

    @Test("Two controls with the same token get no labels")
    func sameToken() {
        let request = quickRequest(quickButtons(3) + [quickButton(1, .init(x: 500, y: 500, width: 40, height: 20))])
        #expect(QuickModeTypingState.begin(request) == .failure(.wrongControl))
    }
}
