/// The look of the overlay, ready to draw: the settings together with what the person has chosen in macOS.
public struct VisualTheme: Equatable, Sendable {
    public let isHighContrast: Bool
    /// The screen shines through the backdrop blurred, as macOS does it. Without this, it stays sharp.
    public let isTranslucent: Bool
    /// False if animations are off in the settings, and with Reduce Motion in macOS.
    public let isAnimated: Bool
    public let hasEdgeGlow: Bool
    /// False hides the short instructions in the status line.
    package let showsOnScreenHints: Bool
    /// The opacity of the grid as a whole. All that lies over it is opaque, so that a person can read it on every
    /// screen.
    public let gridOpacity: Double
    /// With Increase Contrast in macOS, a person looks only through the backdrop, the chosen region and the glow. Then
    /// these have the opacity of the settings instead.
    public let surfaceOpacity: Double
    public let fontSize: Double
    public let lineWidth: Double
    public let cellLineWidth: Double
    public let markSize: Double
    public let markLineWidth: Double
    private let colors: [OverlayColor: ThemeColor]

    public init(_ appearance: OverlayAppearance, macOS: SystemAppearance) {
        let look = macOS.highContrast ? OverlayLook.highContrast : .standard
        isHighContrast = macOS.highContrast
        isTranslucent = appearance.isTranslucent && !macOS.reduceTransparency && !macOS.highContrast
        isAnimated = appearance.isAnimated && !macOS.reduceMotion
        hasEdgeGlow = appearance.hasEdgeGlow
        showsOnScreenHints = appearance.showsHints
        gridOpacity = macOS.highContrast ? 1 : appearance.opacity
        surfaceOpacity = macOS.highContrast ? appearance.opacity : 1
        fontSize = appearance.fontSize
        lineWidth = appearance[look].lineWidth
        cellLineWidth = appearance[look].cellLineWidth
        markSize = appearance.markSize
        markLineWidth = appearance.markLineWidth
        // The settings have checked the colors already.
        colors = OverlayColor.allCases.reduce(into: [:]) { $0[$1] = ThemeColor(appearance.color(of: $1, in: look)) }
    }

    public func color(_ part: OverlayColor) -> ThemeColor { colors[part] ?? .black }

    /// What lies below a text: this part on the backdrop without its transparency. It hides what is below it, so that
    /// the text has the contrast that the settings were checked for, on every screen.
    public func plate(_ part: OverlayColor) -> ThemeColor { color(part).on(color(.backdrop).opaque) }
}

/// What a person has chosen for all apps, under Accessibility in macOS.
public struct SystemAppearance: Equatable, Sendable {
    public let highContrast: Bool
    public let reduceTransparency: Bool
    public let reduceMotion: Bool

    public init(highContrast: Bool = false, reduceTransparency: Bool = false, reduceMotion: Bool = false) {
        self.highContrast = highContrast
        self.reduceTransparency = reduceTransparency
        self.reduceMotion = reduceMotion
    }
}
