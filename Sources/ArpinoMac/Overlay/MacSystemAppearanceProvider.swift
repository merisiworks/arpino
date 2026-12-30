import AppKit
import ArpinoCore

/// The display options that the person has chosen under Accessibility in macOS. The theme follows them.
@MainActor
public enum MacSystemAppearanceProvider {
    public static func current() -> SystemAppearance {
        let workspace = NSWorkspace.shared
        return SystemAppearance(
            highContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )
    }
}
