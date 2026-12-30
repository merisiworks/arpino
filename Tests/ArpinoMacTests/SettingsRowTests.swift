import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@Suite("The rows of the Settings window")
struct SettingsRowTests {
    private static let rows = SettingsGroup.all.flatMap(\.rows)

    @Test("Every setting of the file has one row, apart from those that only the file has")
    func everySetting() {
        let places = Self.rows.map(\.place)
        #expect(Set(places).count == places.count)
        #expect(Set(SettingsRules.places).symmetricDifference(places) == [
            "schemaVersion", "appearance.cellLineWidth", "appearance.highContrast.cellLineWidth",
            "appearance.markSize", "appearance.markLineWidth",
        ])
    }

    @Test("Every setting has words for its default, and a pane that shows it", arguments: rows)
    func words(_ row: SettingsRow) {
        #expect(!row.words(in: .defaults).isEmpty && row.change.hasPrefix("Change "))
        let pane = SettingsPane(showing: [row.place])
        let groups: [SettingsPane: [String]] = [
            .general: ["Target guidance", "Loupe", "Mac"],
            .shortcuts: ["Shortcuts in every app", "Grid keys", "Action keys", "Drag key", "Free Mode keys"],
            .behavior: ["Free Mode", "Nudge"], .appearance: ["Appearance"],
        ]
        let group = SettingsGroup.all.first { $0.has(row.place) }
        #expect(groups[pane]?.contains(group?.title ?? "") == true)
    }

    @Test("The file accepts both ends of every slider, and one in percent ends where the file does", arguments: rows)
    func sliders(_ row: SettingsRow) throws {
        guard case .number(let style) = row.control, let range = style.slider else { return }
        for end in [range.lowerBound, range.upperBound] {
            _ = try SettingsDocument.new.changed(by: .values([row.place: style.value(near: end)]))
        }
        guard style.factor != 1 else { return }
        for beyond in [range.lowerBound - style.step, range.upperBound + style.step] {
            #expect(throws: SettingsProblems.self) {
                try SettingsDocument.new.changed(by: .values([row.place: style.value(near: beyond)]))
            }
        }
    }

    @Test("The slider for the lines goes up to the thickest ones of its look", arguments: OverlayLook.allCases)
    func thickestLines(look: OverlayLook) throws {
        let row = SettingsRow.lineWidth(in: look)
        guard case .number(let style) = row.control, let range = style.slider else { throw CancellationError() }
        #expect(throws: SettingsProblems.self) {
            try SettingsDocument.new.changed(by: .values([row.place: JSONValue(range.upperBound + style.step)]))
        }
    }

    @Test("A number is read as people write it in their language, and nothing else is a number", arguments: [
        ("en_US", "1.5", 1.5), ("en_US", " 1200 ", 1200), ("en_US", "-3", nil), ("en_US", "1,5", nil),
        ("en_US", "1e3", nil), ("en_US", "3 points", nil), ("en_US", "", nil), ("en_US", ".", nil),
        ("de_DE", "1,5", 1.5), ("de_DE", "1.5", nil), ("ar_EG", "١٫٥", 1.5),
    ] as [(String, String, Double?)])
    func numbers(language: String, text: String, number: Double?) {
        let style = NumberStyle("pt", step: 1), locale = Locale(identifier: language)
        let value = style.value(of: text, locale: locale)
        #expect(value == number.map { JSONValue($0) })
        // The field shows a number in the same way.
        if value != nil { #expect(style.value(of: style.text(value, locale: locale), locale: locale) == value) }
    }

    @Test("A number shows all its digits, because zero can mean something else than a small number")
    func digits() throws {
        let row = try #require(SettingsRow.at("freeMode.closeAfterSeconds"))
        func words(_ text: String) throws -> String {
            row.words(in: try SettingsDocument("{ \"freeMode\": { \"closeAfterSeconds\": \(text) } }").settings)
        }
        let unit = "seconds without a key (0 keeps it open)"
        for (text, shown) in [("0", "0"), ("0.001", "0.001"), ("2.50", "2.5"), ("1e-7", "0.0000001"), ("10", "10")] {
            #expect(try words(text) == "\(shown) \(unit)")
        }
        #expect(SettingsRow.opacity.words(in: try .with(["appearance.opacity": 0.12345])) == "12.345 %")
    }

    @Test("The arrows go to the next multiple of the step, and the file gets a short number")
    func arrows() {
        let style = NumberStyle("×", step: 0.1)
        #expect(style.value(after: 0.55, up: true) == 0.6 && style.value(after: 0.55, up: false) == 0.5)
        #expect(style.value(after: 0.2, up: true) == 0.3 && style.value(after: 0.3, up: false) == 0.2)
        #expect(style.value(near: 0.7000000000000001) == 0.7)
        let percent = NumberStyle("%", step: 1, factor: 100)
        #expect(percent.text(0.57) == "57" && percent.value(near: 57.4) == 0.57)
    }
}
