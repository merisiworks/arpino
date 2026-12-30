@testable import ArpinoCore

extension OverlayAppearance {
    /// The look that Arpino comes with.
    static let defaults = ArpinoSettings.defaults.appearance

    /// The defaults, but with these values of the settings file, such as `["appearance.fontSize": 18]`.
    static func with(_ values: [SettingsPlace: JSONValue]) throws -> OverlayAppearance {
        try ArpinoSettings.with(values).appearance
    }
}

extension VisualTheme {
    /// The theme of the look that Arpino comes with.
    static let defaults = VisualTheme(.defaults, macOS: SystemAppearance())

    /// The theme of the defaults with these values of the settings file, such as `["appearance.fontSize": 18]`.
    static func with(
        _ values: [SettingsPlace: JSONValue], macOS: SystemAppearance = SystemAppearance()
    ) throws -> VisualTheme {
        VisualTheme(try .with(values), macOS: macOS)
    }
}
