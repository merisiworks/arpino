import ArpinoWindowsLogic
import Foundation
import MerisiCore

extension WindowsTrayWording {
    /// Linux has no administrator windows or secure desktop in this sense; the
    /// first two are never shown, and stay true if they ever were.
    public static let linux = WindowsTrayWording(
        elevatedForegroundWindow: Context(
            tooltipPhrase: "cannot control this window",
            statusLine: "Arpino is not controlling this window."),
        secureDesktop: Context(
            tooltipPhrase: "waiting",
            statusLine: "Arpino is waiting while the system asks for a password."),
        sessionLocked: Context(
            tooltipPhrase: "waiting (screen locked)",
            statusLine: "Arpino is waiting while the screen is locked."))
}

public enum LinuxConfigurationLocation {
    /// The folder settings live under: `$XDG_CONFIG_HOME`, or `~/.config`.
    /// The standard says a relative value must be ignored.
    public static func root(environment: [String: String]) -> String? {
        if let value = environment["XDG_CONFIG_HOME"], value.hasPrefix("/") { return trimmed(value) }
        guard let home = environment["HOME"], home.hasPrefix("/") else { return nil }
        return trimmed(home) + "/.config"
    }

    public static func paths(root: String) -> WindowsConfigurationPaths? {
        guard root.hasPrefix("/") else { return nil }
        return WindowsConfigurationPaths(directory: trimmed(root) + "/arpino", separator: "/")
    }

    private static func trimmed(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path == "/" ? "" : path
    }
}

/// KDE's settings for the overlay and the panel.
public struct LinuxDesktopAppearance {
    public let system: SystemAppearance
    public let darkTrayInk: Bool

    public init(kdeglobals text: String) {
        var group = ""
        var animation: Double?
        var scheme = ""
        var lightBackground: Bool?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]") {
                group = String(line.dropFirst().dropLast())
                continue
            }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            switch (group, key) {
            case ("KDE", "AnimationDurationFactor"): animation = Double(value)
            case ("General", "ColorScheme"): scheme = value
            case ("Colors:Window", "BackgroundNormal"):
                // A custom scheme's name need not say whether it is light.
                let rgb = value.split(separator: ",", omittingEmptySubsequences: false)
                if rgb.count == 3, let r = UInt8(rgb[0]), let g = UInt8(rgb[1]), let b = UInt8(rgb[2]) {
                    lightBackground = (299 * Int(r) + 587 * Int(g) + 114 * Int(b)) >= 128_000
                }
            default: break
            }
        }
        let plain = scheme.lowercased().filter(\.isLetter)
        darkTrayInk = lightBackground ?? (plain == "breeze" || plain.contains("light"))
        system = SystemAppearance(
            highContrast: plain.contains("highcontrast"), reduceTransparency: false,
            // Plasma's animation speed slider at "Instant" writes 0.
            reduceMotion: animation == 0, reducedEffects: false)
    }

    public static func appearance(kdeglobals text: String) -> SystemAppearance {
        Self(kdeglobals: text).system
    }

    public static var current: Self {
        let path = LinuxConfigurationLocation.root(environment: ProcessInfo.processInfo.environment)
            .map { $0 + "/kdeglobals" }
        let data = path.flatMap { try? readLinuxFile($0, limit: 1 << 20) } ?? Data()
        return Self(kdeglobals: String(decoding: data, as: UTF8.self))
    }
}

/// KDE's settings for contrast and animation speed.
public func currentLinuxAppearance() -> SystemAppearance {
    LinuxDesktopAppearance.current.system
}
