import ArpinoCore
import Foundation

/// A setting as the Settings window names it. The panes, the list of an import, the Edit menu and every sentence about
/// a setting use these names.
struct SettingsRow: Identifiable, Sendable {
    enum Control: Sendable {
        case onOff
        /// A few values with their names.
        case choice([(value: JSONValue, name: String)])
        case number(NumberStyle)
        /// One key without modifiers.
        case key
        case gridKeys
        /// A key with modifiers. Those that open a mode can also be a tap, and two of them can be off.
        case shortcut(ShortcutChoice, @Sendable (ArpinoSettings) -> ActivationShortcut?)
        /// The key that drags and its gesture, or neither.
        case drag
        /// The person's own colors for one look.
        case colors
    }

    enum ShortcutChoice: Sendable {
        case keys, keysOrTap, keysOrTapOrOff
    }

    /// Where the settings file has it.
    let place: SettingsPlace
    let title: String
    let control: Control
    /// What the Edit menu calls a change of it, after "Undo".
    let change: String

    var id: SettingsPlace { place }

    /// `noun` stands in the Edit menu instead of a long title.
    init(_ place: SettingsPlace, _ title: String, _ control: Control, noun: String? = nil) {
        self.place = place
        self.title = title
        self.control = control
        let noun = noun ?? title.capitalized
        change = switch control {
        case .key: "Change \(noun) Key"
        case .shortcut: "Change \(noun) Shortcut"
        default: "Change \(noun)"
        }
    }

    /// What the setting is, in words.
    func words(in settings: ArpinoSettings) -> String {
        let value = settings.values[place]
        switch control {
        case .onOff: return value == true ? "On" : "Off"
        case .choice(let choices): return choices.first { $0.value == value }?.name ?? ""
        case .number(let style): return "\(style.text(value)) \(style.unit)"
        case .key: return settings.key(at: place).map(KeyLegends.name(of:)) ?? "Off"
        case .gridKeys: return settings.runtime.gridKeys.labels.joined(separator: " ")
        case .shortcut(_, let shortcut): return shortcut(settings)?.label ?? "Off"
        case .drag:
            guard let drag = settings.runtime.dragControl else { return "Off" }
            return "\(KeyLegends.name(of: drag.key)). \(drag.gesture.words)"
        case .colors:
            let own = settings.appearance[place.isIn("appearance.highContrast") ? .highContrast : .standard].colors
            return own.isEmpty ? "Those of the colorway" : Self.words(for: own)
        }
    }

    /// The colors with their names in the window. The file can also give the parts of a role different colors, or have
    /// one for a part that the window does not show.
    private static func words(for colors: [OverlayColor: String]) -> String {
        let roles = ColorRole.allCases.filter { role in role.parts.allSatisfy { colors[$0] == colors[role.parts[0]] } }
        let named = roles.compactMap { role in colors[role.parts[0]].map { "\(role.rawValue) \($0)" } }
        let others = OverlayColor.allCases.filter { part in !roles.contains { $0.parts.contains(part) } }
        return (named + others.compactMap { part in colors[part].map { "\(part.rawValue) \($0)" } })
            .joined(separator: ", ")
    }
}

extension DragControl.Gesture {
    var words: String {
        switch self {
        case .toggle: "Tap to pick up, tap to drop"
        case .hold: "Hold to carry, release to drop"
        }
    }
}

extension ArpinoSettings {
    /// The name of the key at this place of the settings file. Nil if there is none.
    func key(at place: SettingsPlace) -> String? {
        if case .string(let name)? = values[place] { name } else { nil }
    }
}

/// Settings that stand together in a box, with one button for their defaults.
struct SettingsGroup: Sendable {
    let title: String
    /// What the titles do not say.
    var note: String?
    /// A long group has two columns.
    let columns: [[SettingsRow]]
    /// Everything at this place of the file belongs to the group, also what has no row.
    var whole: SettingsPlace?

    var rows: [SettingsRow] { columns.flatMap { $0 } }

    func has(_ place: SettingsPlace) -> Bool {
        whole.map(place.isIn) ?? rows.contains { place.isIn($0.place) }
    }
}

// MARK: - General

extension SettingsRow {
    static let guidance = SettingsRow(
        "controls.guided", "Target guidance", .choice([(true, "Guided"), (false, "Off")]))
    static let automaticMove = SettingsRow(
        "controls.moveToOnlyControl", "Move the pointer to the only control in the chosen square", .onOff,
        noun: "Automatic Move")
    static let loupe = SettingsRow("loupe.enabled", "Enlarge the chosen square", .onOff, noun: "Loupe")
    static let magnification = SettingsRow(
        "loupe.magnification", "Magnification", .number(NumberStyle("×", step: 0.1, slider: 1.1...2.5)))
    static let chromiumApps = SettingsRow(
        "controls.askChromiumApps", "Ask apps built on Chromium to show their controls", .onOff, noun: "Chromium Apps")
}

extension SettingsGroup {
    static let guidance = SettingsGroup(title: "Target guidance", columns: [[.guidance, .automaticMove]])
    static let loupe = SettingsGroup(title: "Loupe", columns: [[.loupe, .magnification]])
    static let mac = SettingsGroup(title: "Mac", columns: [[.chromiumApps]])
}

// MARK: - Shortcuts

extension SettingsRow {
    static let pause = SettingsRow(
        "shortcuts.pause", "Pause and resume", .shortcut(.keys) { .press($0.runtime.pauseShortcut) }, noun: "Pause")
}

extension SettingsGroup {
    static let shortcuts = SettingsGroup(
        title: "Shortcuts in every app",
        note: "A tap counts only if you press nothing else with it. A key shortcut needs two modifier keys, and one of "
            + "them must be ⌘ or ⌃. F13 to F20 also work alone.",
        columns: [[
            SettingsRow("shortcuts.grid", "Grid", .shortcut(.keysOrTap) { $0.runtime.shortcuts.grid }),
            SettingsRow("shortcuts.quickMode", "Quick Mode",
                        .shortcut(.keysOrTapOrOff) { $0.runtime.shortcuts.quickMode }),
            SettingsRow("shortcuts.freeMode", "Free Mode",
                        .shortcut(.keysOrTapOrOff) { $0.runtime.shortcuts.freeMode }),
            .pause,
        ]])

    static let gridKeys = SettingsGroup(
        title: "Grid keys",
        note: "Click a key, then press the one that you want there. The labels of Quick Mode use these keys too.",
        columns: [[SettingsRow("grid.keys", "Grid keys", .gridKeys)]])

    static let actionKeys = SettingsGroup(
        title: "Action keys",
        note: "They work in the grid and in Quick Mode. The overlay shows the selected action: click or move, the "
            + "button and the number of clicks. The Next keys change it. Repeat last click is for Continuous Grid.",
        columns: [[
            SettingsRow("actions.click", "Click", .key),
            SettingsRow("actions.doubleClick", "Double-click", .key),
            SettingsRow("actions.rightClick", "Right-click", .key),
            SettingsRow("actions.middleClick", "Middle-click", .key),
            SettingsRow("grid.repeatKey", "Repeat last click", .key),
        ], [
            SettingsRow("actions.confirm", "Selected action", .key),
            SettingsRow("actions.nextAction", "Next action", .key),
            SettingsRow("actions.nextButton", "Next button", .key),
            SettingsRow("actions.nextClickCount", "Next click count", .key),
        ]])

    static let drag = SettingsGroup(
        title: "Drag key",
        note: "Pick an item with the grid, and then the place to drop it. Escape drops it where it is.",
        columns: [[SettingsRow("drag", "Drag", .drag, noun: "Drag Key")]])

    static let freeModeKeys = SettingsGroup(
        title: "Free Mode keys",
        note: "Hold a key to move, to scroll, to change the speed or to hold a mouse button. The arrow keys make exact "
            + "steps, unless you choose them here. With Control, Option or Command, they are shortcuts as usual.",
        columns: [[
            SettingsRow("freeMode.keys.up", "Up", .key),
            SettingsRow("freeMode.keys.left", "Left", .key),
            SettingsRow("freeMode.keys.down", "Down", .key),
            SettingsRow("freeMode.keys.right", "Right", .key),
            SettingsRow("freeMode.keys.slow", "¼ speed", .key),
            SettingsRow("freeMode.keys.fast2x", "2× speed", .key),
            SettingsRow("freeMode.keys.fast4x", "4× speed", .key),
            SettingsRow("freeMode.keys.fast8x", "8× speed", .key),
        ], [
            SettingsRow("freeMode.keys.leftButton", "Left button", .key),
            SettingsRow("freeMode.keys.rightButton", "Right button", .key),
            SettingsRow("freeMode.keys.middleButton", "Middle button", .key),
            SettingsRow("freeMode.keys.backButton", "Back button", .key),
            SettingsRow("freeMode.keys.forwardButton", "Forward button", .key),
            SettingsRow("freeMode.keys.scrollUp", "Scroll up", .key),
            SettingsRow("freeMode.keys.scrollDown", "Scroll down", .key),
            SettingsRow("freeMode.keys.scrollLeft", "Scroll left", .key),
            SettingsRow("freeMode.keys.scrollRight", "Scroll right", .key),
        ]])
}

// MARK: - Behavior

extension SettingsRow {
    static let letterNudge = SettingsRow("nudge.wasd", "Letter keys", .onOff, noun: "Nudge with Letter Keys")
}

extension SettingsGroup {
    static let freeMode = SettingsGroup(title: "Free Mode", columns: [[
        SettingsRow("freeMode.speed", "Pointer speed", .number(NumberStyle("points per second", step: 50))),
        SettingsRow("freeMode.easeInMilliseconds", "Time to full speed", .number(NumberStyle("milliseconds", step: 50)),
                    noun: "Time to Full Speed"),
        SettingsRow("freeMode.scrollLines", "Scroll amount", .number(NumberStyle("lines for each key press", step: 1))),
        SettingsRow("freeMode.scrollSpeed", "Scroll speed",
                    .number(NumberStyle("points per second, while you hold the key", step: 50))),
        SettingsRow("freeMode.closeAfterSeconds", "Close after",
                    .number(NumberStyle("seconds without a key (0 keeps it open)", step: 1)), noun: "Closing Time"),
    ]])

    static let nudge = SettingsGroup(
        title: "Nudge",
        note: "An arrow key moves the chosen spot, or the pointer in Free Mode, by one step, and with Shift by ten.",
        columns: [[
            SettingsRow("nudge.step", "Step", .number(NumberStyle("points", step: 1)), noun: "Nudge Step"),
            .letterNudge,
            SettingsRow("nudge.holdMilliseconds", "Hold time",
                        .number(NumberStyle("milliseconds until the letter keys nudge", step: 10))),
        ]])
}

// MARK: - Appearance

extension SettingsRow {
    static let colorway = SettingsRow("appearance.colorway", "Colorway", .choice(Colorway.allCases.map {
        (.string($0.rawValue), $0.name)
    }))
    static let opacity = SettingsRow(
        "appearance.opacity", "Grid opacity", .number(NumberStyle("%", step: 1, slider: 10...100, factor: 100)))
    static let labelSize = SettingsRow(
        "appearance.fontSize", "Grid label size", .number(NumberStyle("pt", step: 1, slider: 8...36)))
    static let translucency = SettingsRow("appearance.translucent", "Translucent backdrop", .onOff)
    static let animations = SettingsRow("appearance.animations", "Animations", .onOff)
    static let edgeGlow = SettingsRow("appearance.edgeGlow", "Rainbow edge glow", .onOff)
    static let hints = SettingsRow("appearance.hints", "On-screen hints", .onOff)

    /// The border of the grid. The lines between the cells keep their share of it.
    static func lineWidth(in look: OverlayLook) -> SettingsRow {
        look == .standard
            ? SettingsRow("appearance.lineWidth", "Line thickness",
                          .number(NumberStyle("pt", step: 0.25, slider: 0.25...10)))
            : SettingsRow("appearance.highContrast.lineWidth", "Line thickness in High Contrast",
                          .number(NumberStyle("pt", step: 0.25, slider: 0.25...12)),
                          noun: "Line Thickness in High Contrast")
    }

    static func colors(in look: OverlayLook) -> SettingsRow {
        look == .standard
            ? SettingsRow("appearance.colors", "Colors", .colors)
            : SettingsRow("appearance.highContrast.colors", "Colors in High Contrast", .colors)
    }
}

extension SettingsGroup {
    static let appearance = SettingsGroup(title: "Appearance", columns: [[
        .colorway, .opacity, .labelSize, .translucency, .animations, .edgeGlow, .hints,
    ] + OverlayLook.allCases.flatMap { [.lineWidth(in: $0), .colors(in: $0)] }], whole: "appearance")

    static let all = [
        guidance, loupe, mac, shortcuts, gridKeys, actionKeys, drag, freeModeKeys, freeMode, nudge, appearance,
    ]
}

extension OverlayLook {
    /// What belongs only to this look.
    var places: [SettingsPlace] {
        switch self {
        case .standard: ["appearance.lineWidth", "appearance.cellLineWidth", "appearance.colors"]
        case .highContrast: ["appearance.highContrast"]
        }
    }
}

// MARK: - Sentences

extension SettingsRow {
    /// The row with this place of the settings file. Nil if the window has none.
    static func at(_ place: SettingsPlace) -> SettingsRow? {
        SettingsGroup.all.lazy.flatMap(\.rows).first { place.isIn($0.place) }
    }

    /// What is wrong, with the names of keys, settings and colors that the window uses. The file has others.
    static func sentence(for problem: SettingsProblem) -> String {
        var sentence = problem.message
        // The file has a wrong word there. The window has a key that Arpino does not know.
        if ["Must be a key name", "Must be a shortcut"].contains(where: sentence.hasPrefix) {
            return "Arpino can't use this key."
        }
        // The examples are for the file too.
        if let examples = sentence.range(of: ", such as \"") {
            sentence.replaceSubrange(examples.lowerBound..., with: ".")
        }
        // The name of a key comes first, in quotes.
        if sentence.hasPrefix("\""), let end = sentence.dropFirst().firstIndex(of: "\"") {
            let key = String(sentence[..<end].dropFirst())
            let name = ActivationGestureModifier(rawValue: key)?.name ?? KeyLegends.name(of: key)
            sentence.replaceSubrange(...end, with: name)
        }
        if let other = problem.other, let row = at(other), let place = sentence.range(of: "used by ") {
            sentence.replaceSubrange(place.upperBound..., with: "“\(row.title)”.")
        }
        if sentence.hasPrefix("This setting "), let row = problem.place.flatMap(at) {
            sentence.replaceSubrange(..<sentence.index(sentence.startIndex, offsetBy: 12), with: "“\(row.title)”")
        }
        if sentence.hasPrefix("The contrast of ") {
            for (color, name) in colorNames { sentence = sentence.replacing(" \(color.rawValue) ", with: " \(name) ") }
        }
        return sentence
    }

    /// The colors that a text or a line must stand out from, and these texts and lines.
    private static let colorNames: [OverlayColor: String] = [
        .labels: "the labels", .status: "the status line", .labelPlate: "the label background",
        .selection: "the selection color", .outline: "the badge text", .border: "the structure color",
    ]
}
