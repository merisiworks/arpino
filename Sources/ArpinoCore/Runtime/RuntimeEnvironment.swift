import Foundation

/// What Arpino can do now. The generation grows with every change.
public struct Capability: Equatable, Sendable {
    public var generation: UInt64
    /// macOS lets Arpino read keys and post events.
    public var hasPermission: Bool
    /// Clicks, moves and scrolls are real. If not, the keys change nothing but the overlay.
    public var clicksAreOn: Bool

    public init(generation: UInt64, hasPermission: Bool, clicksAreOn: Bool = false) {
        self.generation = generation
        self.hasPermission = hasPermission
        self.clicksAreOn = clicksAreOn
    }
}

/// Everything around the runtime that a session depends on. A session keeps the environment it was opened with. If that
/// must change, the session ends first.
public struct RuntimeEnvironment: Equatable, Sendable {
    public var configurationGeneration: UInt64
    public var displaySnapshot: DisplaySnapshot
    public var capability: Capability
    public var theme: VisualTheme
    public var settings: RuntimeSettings

    public init(
        configurationGeneration: UInt64, displaySnapshot: DisplaySnapshot, capability: Capability,
        theme: VisualTheme, settings: RuntimeSettings
    ) {
        self.configurationGeneration = configurationGeneration
        self.displaySnapshot = displaySnapshot
        self.capability = capability
        self.theme = theme
        self.settings = settings
    }
}
