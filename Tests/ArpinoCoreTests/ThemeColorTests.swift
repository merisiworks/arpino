import Foundation
@testable import ArpinoCore
import Testing

/// Every text of the overlay has to be readable, whatever is on the screen. The rules are those of the WCAG, the
/// guidelines for accessible web pages. `SettingsProblemTests` has what Arpino says about colors that break them.
@Suite("Colors and their contrast")
struct ThemeColorTests {
    @Test("A color is # and six or eight hexadecimal digits")
    func text() throws {
        let color = try #require(ThemeColor("#FF000080"))
        #expect(color.red == 1 && color.green == 0 && color.blue == 0 && color.alpha == 128.0 / 255)
        #expect(ThemeColor("#22d3ee") == ThemeColor("#22D3EEFF"))
        for text in ["", "red", "22D3EE", "#22D", "#22D3E", "#22D3EE8", "#22D3EE800", "#22D3EG", "#+2D3EE", "#２２D3EE"] {
            #expect(ThemeColor(text) == nil, "\(text)")
        }
    }

    /// The contrast of a text on an opaque plate.
    private func contrast(_ text: String, on plate: String) throws -> Double {
        try #require(ThemeColor.contrast(of: text, on: plate, over: "#808080"))
    }

    @Test("White on black has a contrast of 21, and red on blue one of 2.15")
    func twoColors() throws {
        #expect(try contrast("#FFFFFF", on: "#000000") == 21 && contrast("#000000", on: "#FFFFFF") == 21)
        #expect(try contrast("#808080", on: "#808080") == 1)
        // Red counts 0.2126 and blue 0.0722: (0.2126 + 0.05) / (0.0722 + 0.05).
        #expect(try abs(contrast("#FF0000", on: "#0000FF") - 2.148936170212766) < 1e-12)
        // The formula for dark parts ends between 10 and 11 of 255.
        #expect(try abs(contrast("#0A0A0A", on: "#000000") - (10 / 255.0 / 12.92 + 0.05) / 0.05) < 1e-12)
        let brightness = pow((11 / 255.0 + 0.055) / 1.055, 2.4)
        #expect(try abs(contrast("#0B0B0B", on: "#000000") - (brightness + 0.05) / 0.05) < 1e-12)
    }

    @Test("What is behind a translucent plate or text shows through it. The backdrop counts as opaque")
    func translucency() throws {
        func contrast(_ text: String, _ plate: String, _ backdrop: String) throws -> Double {
            try #require(ThemeColor.contrast(of: text, on: plate, over: backdrop))
        }
        #expect(try contrast("#FFFFFF", "#12345600", "#000000") == 21)
        #expect(try contrast("#FFFFFF", "#12345600", "#00000000") == 21)
        #expect(try contrast("#12345600", "#FFFFFF", "#000000") == 1)
        // Half black over white is the gray in the middle, for the text as for the plate.
        #expect(try contrast("#00000080", "#FFFFFF", "#000000") == contrast("#7F7F7F", "#FFFFFF", "#000000"))
        #expect(try contrast("#000000", "#00000080", "#FFFFFF") == contrast("#000000", "#7F7F7F", "#FFFFFF"))
        #expect(ThemeColor.contrast(of: "red", on: "#000000", over: "#000000") == nil)
    }

    @Test("Every colorway is readable in both looks", arguments: Colorway.allCases, OverlayLook.allCases)
    func colorways(colorway: Colorway, look: OverlayLook) throws {
        for part in OverlayColor.allCases { #expect(ThemeColor(colorway.color(of: part, in: look)) != nil, "\(part)") }
        for (text, plate) in OverlayColor.readable {
            let ratio = try #require(ThemeColor.contrast(
                of: colorway.color(of: text, in: look), on: colorway.color(of: plate, in: look),
                over: colorway.color(of: .backdrop, in: look)))
            #expect(ratio >= look.lowestContrast, "\(text) on \(plate)")
        }
    }

    @Test("Each colorway has its own name and its own colors")
    func names() {
        #expect(Set(Colorway.allCases.map(\.name)).count == Colorway.allCases.count)
        let sets = Colorway.allCases.map { colorway in
            OverlayColor.allCases.map { colorway.color(of: $0, in: .standard) }
        }
        #expect(Set(sets).count == sets.count)
    }
}
