/// The look of the overlay, as the settings file describes it.
public struct OverlayAppearance: Equatable, Sendable {
    /// What one of the two looks has for itself.
    public struct Look: Equatable, Sendable {
        /// The border of the grid.
        public var lineWidth: Double
        public var cellLineWidth: Double
        /// The person's own colors. All others come from the colorway.
        public var colors: [OverlayColor: String]
    }

    public var colorway: Colorway
    public var opacity: Double
    public var isTranslucent: Bool
    /// The short instructions in the status line. Labels, warnings and the text for VoiceOver are always there.
    public var showsHints: Bool
    public var isAnimated: Bool
    public var hasEdgeGlow: Bool
    public var fontSize: Double
    public var markSize: Double
    public var markLineWidth: Double
    public var standard: Look
    public var highContrast: Look

    public subscript(look: OverlayLook) -> Look { look == .standard ? standard : highContrast }

    public func color(of part: OverlayColor, in look: OverlayLook) -> String {
        self[look].colors[part] ?? colorway.color(of: part, in: look)
    }
}
