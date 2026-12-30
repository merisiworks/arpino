@testable import ArpinoCore
import Testing

/// A theme is what the overlay draws. It comes from the look in the settings and from what a person has chosen in
/// macOS, under Accessibility.
@Suite("The theme of the overlay")
struct VisualThemeTests {
    /// The theme of the default look, but with these values of the settings file.
    private func theme(
        _ values: [SettingsPlace: JSONValue] = [:], macOS: SystemAppearance = .init()
    ) throws -> VisualTheme {
        VisualTheme(try .with(values), macOS: macOS)
    }

    /// The names of the values in which two themes differ.
    private func differences(_ one: VisualTheme, _ other: VisualTheme) -> Set<String> {
        func isEqual<Value: Equatable>(_ value: Value, _ other: Any) -> Bool { value == other as? Value }
        let values = zip(Mirror(reflecting: one).children, Mirror(reflecting: other).children)
        return Set(values.compactMap { one, other in
            guard let value = one.value as? any Equatable, isEqual(value, other.value) else { return one.label }
            return nil
        })
    }

    /// All eight combinations of the choices in macOS.
    private static let everyChoiceInMacOS = (0..<8).map {
        SystemAppearance(highContrast: $0 & 1 != 0, reduceTransparency: $0 & 2 != 0, reduceMotion: $0 & 4 != 0)
    }

    // MARK: - From a look to its theme

    private static let ownLook: [SettingsPlace: JSONValue] = [
        "appearance.colorway": "dracula", "appearance.opacity": 0.73, "appearance.fontSize": 18,
        "appearance.lineWidth": 2.5, "appearance.cellLineWidth": 1.7,
        "appearance.markSize": 24, "appearance.markLineWidth": 3,
        "appearance.colors": ["backdrop": "#10203080", "labels": "#FFFFFE", "dragMark": "#ccddee"],
        "appearance.highContrast.lineWidth": 4, "appearance.highContrast.cellLineWidth": 2.3,
        "appearance.highContrast.colors": ["labels": "#F7F7F7", "dragMark": "#FF0000"],
    ]

    @Test("Each part has its own color, or that of the colorway. The two looks have colors and widths of their own")
    func colorsAndSizes() throws {
        let standard = try theme(Self.ownLook)
        let strong = try theme(Self.ownLook, macOS: SystemAppearance(highContrast: true))
        for part in OverlayColor.allCases {
            let own: (String?, String?) = switch part {
            case .backdrop: ("#10203080", nil)
            case .labels: ("#FFFFFE", "#F7F7F7")
            case .dragMark: ("#CCDDEE", "#FF0000")
            default: (nil, nil)
            }
            let colorway = Colorway.dracula
            #expect(standard.color(part) == ThemeColor(own.0 ?? colorway.color(of: part, in: .standard)), "\(part)")
            #expect(strong.color(part) == ThemeColor(own.1 ?? colorway.color(of: part, in: .highContrast)), "\(part)")
        }
        #expect(standard.lineWidth == 2.5 && standard.cellLineWidth == 1.7)
        #expect(strong.lineWidth == 4 && strong.cellLineWidth == 2.3)
        for theme in [standard, strong] {
            #expect(theme.fontSize == 18 && theme.markSize == 24 && theme.markLineWidth == 3)
        }
    }

    @Test("A plate is opaque: its color lies on the backdrop without its transparency")
    func plate() throws {
        let theme = try theme([
            "appearance.colors.backdrop": "#00000010", "appearance.colors.labelPlate": "#804000FF",
            "appearance.colors.selection": "#33333380", "appearance.colors.labels": "#FFFFFF",
        ])
        #expect(theme.plate(.labelPlate) == ThemeColor("#804000"))
        let mixed = theme.plate(.selection)
        #expect(mixed.alpha == 1 && abs(mixed.red - 0.2 * 128 / 255) < 1e-12)
    }

    // MARK: - What each choice changes

    @Test("Increase Contrast leaves only surfaces translucent and nothing blurred, and Reduce Motion stops all motion",
          arguments: everyChoiceInMacOS)
    func choicesInMacOS(macOS: SystemAppearance) throws {
        let theme = try theme(macOS: macOS)
        #expect(theme.isHighContrast == macOS.highContrast)
        #expect(theme.isTranslucent == (!macOS.reduceTransparency && !macOS.highContrast))
        #expect(theme.gridOpacity == (macOS.highContrast ? 1 : 0.5))
        #expect(theme.surfaceOpacity == (macOS.highContrast ? 0.5 : 1))
        #expect(theme.isAnimated == !macOS.reduceMotion)
    }

    @Test("Each of these choices in the settings changes one thing", arguments: everyChoiceInMacOS)
    func independentChoices(macOS: SystemAppearance) throws {
        func changes(_ place: SettingsPlace, _ value: JSONValue) throws -> Set<String> {
            try differences(theme(macOS: macOS), theme([place: value], macOS: macOS))
        }
        #expect(try changes("appearance.opacity", 1) == [macOS.highContrast ? "surfaceOpacity" : "gridOpacity"])
        #expect(try changes("appearance.hints", false) == ["showsOnScreenHints"])
        #expect(try changes("appearance.edgeGlow", false) == ["hasEdgeGlow"])
        #expect(try changes("appearance.translucent", false)
            == (macOS.reduceTransparency || macOS.highContrast ? [] : ["isTranslucent"]))
        #expect(try changes("appearance.animations", false) == (macOS.reduceMotion ? [] : ["isAnimated"]))
    }
}
