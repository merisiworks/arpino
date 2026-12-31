import ArpinoLinuxLogic
import MerisiCore
import Testing

struct LinuxKeyboardLegendsTests {
    private typealias Map = [String: String]
    private let cyrillic: Map = ["A": "ф", "Q": "й", "Y": "н", "Z": "я", "1": "1"]
    private let french: Map = ["A": "q", "Q": "a", "2": "é"]
    private let german: Map = ["Z": "y", "Y": "z", "Semicolon": "ö"]

    private func read(_ legends: inout LinuxKeyboardLegends, _ group: UInt32, _ maps: [Map]) -> KeyLegend {
        legends.legend(group: group, count: UInt32(maps.count)) { index, code, shift in
            guard let name = LinuxKeyTable.name(code), let value = maps[Int(index)][name] else { return 0 }
            let glyph = shift ? (value == "é" ? "2" : value.uppercased()) : value
            return glyph.unicodeScalars.first!.value
        }
    }

    @Test func newGroupUsesTheLastLatinLayoutForDisplayAndQuickSearch() {
        var legends = LinuxKeyboardLegends()
        let layouts = [cyrillic, german, french]
        let first = read(&legends, 0, layouts)
        #expect(first.glyph(forKey: "Z") == "Y")
        #expect(first.searchCharacter(forKey: "Semicolon") == "o")
        let next = read(&legends, 2, layouts)
        #expect(next.glyph(forKey: "A") == "Q")
        #expect(next.glyph(forKey: "2") == "é")
        #expect(next.searchCharacter(forKey: "2") == "e")
        #expect(read(&legends, 0, layouts) == next)
        #expect(read(&legends, 1, layouts) == first)
        #expect(read(&legends, 0, layouts) == first)
    }

    @Test func replacementUsesOnlySymbolsStillReportedByTheSeat() {
        var legends = LinuxKeyboardLegends()
        let original = read(&legends, 1, [cyrillic, german])
        #expect(read(&legends, 0, [cyrillic, french]).glyph(forKey: "A") == "Q")
        #expect(read(&legends, 0, [cyrillic, cyrillic, german]) == original)
        #expect(read(&legends, 0, [cyrillic]) == .unitedStates)
        #expect(read(&legends, 0, []) == .unitedStates)
        #expect(read(&legends, .max, [german]) == .unitedStates)
        let invalid = legends.legend(group: 0, count: .max) { _, _, _ in
            Issue.record("invalid map read")
            return 0
        }
        #expect(invalid == .unitedStates)
    }

    @Test func duplicatesAreRejectedAndNumberRowsCannotDecideTheScript() {
        var legends = LinuxKeyboardLegends()
        #expect(read(&legends, 0, [["A": "q", "Q": "q"]]) == .unitedStates)
        let mixed = cyrillic.merging(["W": "w", "2": "2", "3": "3"]) { old, _ in old }
        #expect(read(&legends, 0, [mixed, french]).glyph(forKey: "Q") == "A")
    }
}
