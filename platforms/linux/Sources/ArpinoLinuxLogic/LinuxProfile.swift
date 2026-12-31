import ArpinoCore
import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// A public-format Arpino document. Starting the listener or checking a file
/// never converts a profile on disk. Only an explicit edit writes this format.
public struct LinuxProfile: Equatable, Sendable {
    public let document: SettingsDocument
    public let isLegacy: Bool
    public var settings: ArpinoSettings { document.settings }

    // The document language is shared with the Mac. Option means Alt and
    // Command means Super on Linux. A missing grid shortcut uses Right Ctrl.
    public static let initial = try! SettingsDocument.new.changed(by: .values([
        "shortcuts.grid": "tap rightControl", "shortcuts.pause": "control+option+shift+P",
        // Wayland exposes a blur region, without a per-window strength control.
        "appearance.translucent": false
    ]))

    public static let defaults = initial.settings
    public static let standard = LinuxProfile(document: initial)

    private static let documentation = PlatformSettings.documentation(
        defaults: defaults, description: "Omitted keys use Linux defaults. Use arpino check to detect conflicts.",
        notes: [
            "shortcuts": "Use option for Alt and command for Super. Release the shortcut before typing.",
            "shortcuts.pause": "Preferred Pause shortcut. Set it up in the tray and check Plasma’s assignment.",
            "controls.askChromiumApps": "Kept for Mac profiles. On Linux, Arpino reads controls exposed by AT-SPI.",
            "loupe.enabled": "Offer to enlarge the chosen square. Share a display from the tray to start the loupe.",
            "appearance.animations": "Animate the overlay when desktop effects are enabled.",
            "appearance.highContrast": "The look in high contrast mode."
        ])
    public static var example: String { documentation.example }
    public static var schema: String { documentation.schema }

    public init(document: SettingsDocument, isLegacy: Bool = false) {
        self.document = document
        self.isLegacy = isLegacy
    }

    public init(
        _ bytes: Data, legacyDefault: Data? = nil, guidance: LinuxGuidanceSettings? = nil
    ) throws {
        // Parse with the bounded JSONC reader first. A malformed new file
        // must never be interpreted as an empty configuration.
        do {
            self.init(document: try SettingsDocument(bytes, defaults: Self.defaults))
        } catch {
            guard bytes.count <= WindowsConfigurationLoader.maximumBytes,
                  let old = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let name = old["platformProfile"] as? String, ["linux", "windows"].contains(name)
            else { throw error }
            let profile: PlatformProfile = name == "linux" ? .linux : .windows
            let compiled = ConfigurationCompiler.compileCompleteDocument(
                ConfigurationDocument(data: bytes), requestedPlatform: profile)
            guard let valid = compiled.normalizedConfiguration else { throw LinuxSettingsError.invalid }
            _ = try LinuxSettingsEditor.validate(valid)
            let packaged = legacyDefault.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let data = try LegacyProfile(source: old, packaged: packaged ?? [:]).converted(guidance)
            self.init(document: try SettingsDocument(data, defaults: Self.defaults), isLegacy: true)
        }
    }

    public static func explanation(_ error: Error) -> String {
        if let problems = error as? SettingsProblems {
            return problems.all.map(\.description).joined(separator: "\n")
        }
        if let error = error as? LinuxSettingsError { return error.rawValue }
        return String(describing: error)
    }
}

private struct LegacyProfile {
    typealias Object = [String: Any]
    let source: Object
    let packaged: Object

    private func get(_ path: String, in object: Object? = nil) -> Any? {
        path.split(separator: ".").reduce((object ?? source) as Any?) { ($0 as? Object)?[String($1)] }
    }

    private func shortcut(_ key: String) throws -> Any {
        guard let binding = source[key] as? Object else { return NSNull() }
        let names = ["rightAlt": "rightOption", "rightMeta": "rightCommand", "alt": "option", "meta": "command"]
        if let modifier = binding["modifier"] as? String, let trigger = binding["trigger"] as? String {
            return (trigger == "doubleTap" ? "doubleTap " : "tap ") + (names[modifier] ?? modifier)
        }
        guard let key = binding["key"] as? String, let modifiers = binding["modifiers"] as? [String]
        else { throw LinuxSettingsError.opening }
        return (modifiers.map { names[$0] ?? $0 } + [key]).joined(separator: "+")
    }

    func converted(_ guidance: LinuxGuidanceSettings?) throws -> Data {
        guard let matrix = get("grid.matrix") as? [[String]] else { throw LinuxSettingsError.invalid }
        var settings: Object = [
            "schemaVersion": 1,
            "shortcuts": try ["grid": shortcut("activation"), "quickMode": shortcut("quickActivation"),
                              "pause": shortcut("pauseToggle")],
            "grid": ["keys": matrix.map { $0.joined(separator: " ") },
                     "repeatKey": get("grid.repeatLastActionKey") ?? "Tab"],
            "drag": get("dragControl") ?? NSNull()
        ]
        if let guidance {
            settings["controls"] = ["guided": guidance.enabled, "moveToOnlyControl": guidance.automaticMove]
        }
        func mapped(_ fields: [String: String], prefix: String = "") -> Object {
            fields.compactMapValues { get(prefix + $0) }
        }
        settings["actions"] = mapped([
            "click": "primarySingleKey", "doubleClick": "primaryDoubleKey",
            "middleClick": "middleSingleKey", "rightClick": "secondarySingleKey",
            "confirm": "confirmKey", "nextAction": "actionCycleKey",
            "nextButton": "buttonCycleKey", "nextClickCount": "clickCountCycleKey"
        ], prefix: "inOverlayActions.")
        settings["nudge"] = mapped([
            "step": "pointer.nudgeStepLogicalUnits", "wasd": "grid.enableWASDWhileHoldingSpace",
            "holdMilliseconds": "grid.finalKeyHoldMilliseconds"
        ])
        var free = mapped([
            "speed": "freeMode.baseLogicalUnitsPerSecond", "easeInMilliseconds": "freeMode.easeInMilliseconds",
            "closeAfterSeconds": "freeMode.autoOffSeconds", "scrollLines": "scroll.lineStep",
            "scrollSpeed": "scroll.continuousLogicalUnitsPerSecond"
        ])
        free["keys"] = mapped([
            "up": "upKey", "left": "leftKey", "down": "downKey", "right": "rightKey",
            "slow": "slowKey", "fast2x": "fast2Key", "fast4x": "fast4Key", "fast8x": "fast8Key",
            "leftButton": "primaryButtonKey", "rightButton": "secondaryButtonKey", "middleButton": "middleButtonKey",
            "backButton": "backButtonKey", "forwardButton": "forwardButtonKey",
            "scrollUp": "scrollUpKey", "scrollDown": "scrollDownKey", "scrollLeft": "scrollLeftKey",
            "scrollRight": "scrollRightKey"
        ], prefix: "freeMode.")
        settings["freeMode"] = free
        var look = mapped([
            "opacity": "backdrop.masterOpacity", "hints": "showOnScreenHints", "animations": "motion.uiAnimations",
            "edgeGlow": "grid.rainbowEdgeGlow", "fontSize": "text.fontSize", "lineWidth": "grid.lineWidth",
            "cellLineWidth": "grid.subgridLineWidth", "markSize": "cursor.size", "markLineWidth": "cursor.strokeWidth"
        ], prefix: "appearance.")
        if let style = get("appearance.backdrop.style") as? String { look["translucent"] = style == "systemTranslucent" }
        // Let old factory colors follow the new palette. Keep explicit overrides.
        func colors(_ keys: [String: String], prefix: String) -> Object {
            keys.compactMapValues { path in
                guard let color = get(prefix + path) as? String,
                      color != get(prefix + path, in: packaged) as? String else { return nil }
                return color
            }
        }
        look["colors"] = colors([
            "backdrop": "backdrop.tint", "border": "grid.primaryStroke", "lines": "grid.mutedStroke",
            "smallLines": "grid.subgridStroke", "selection": "grid.selectedFill", "labels": "text.primary",
            "status": "text.secondary", "labelPlate": "text.backing", "outline": "text.outline",
            "clickMark": "cursor.default", "moveMark": "cursor.move", "dragMark": "cursor.drag",
            "otherButtonMark": "cursor.alternate"
        ], prefix: "appearance.")
        var high = mapped(["lineWidth": "lineWidth", "cellLineWidth": "subgridLineWidth"],
                          prefix: "appearance.highContrast.")
        high["colors"] = colors([
            "backdrop": "backdropTint", "border": "primaryStroke", "lines": "mutedStroke",
            "selection": "selectedFill", "labels": "primaryText", "status": "secondaryText",
            "labelPlate": "labelBacking", "outline": "labelOutline"
        ], prefix: "appearance.highContrast.")
        look["highContrast"] = high
        settings["appearance"] = look
        return try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys]) + Data([10])
    }
}
