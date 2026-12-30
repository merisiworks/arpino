import Foundation

/// The settings of a file that has passed its check, or the defaults.
public struct ArpinoSettings: Equatable, Sendable {
    /// Every value, also of the keys that the file leaves out.
    public let values: JSONValue
    /// What the keys do.
    public let runtime: RuntimeSettings
    public let appearance: OverlayAppearance
    public let loupe: LoupeSettings
    /// Arpino may ask apps that are built on Chromium to describe their controls.
    public let asksChromiumApps: Bool

    public static let defaults = ArpinoSettings(checked: SettingsRules.defaults)

    /// The values must have passed the check of a file, so each one is there and has its type.
    init(checked values: JSONValue) {
        self.values = values
        let checked = CheckedValues(values: values)
        runtime = RuntimeSettings(checked)
        appearance = OverlayAppearance(checked)
        loupe = LoupeSettings(isOn: checked.isTrue("loupe.enabled"),
                              magnification: checked.number("loupe.magnification"))
        asksChromiumApps = checked.isTrue("controls.askChromiumApps")
    }

    /// The settings that have another value there, in the order of `docs/configuration.md`. The drag key and its
    /// gesture are one setting, and so are the colors of a look.
    public func places(differingFrom other: ArpinoSettings) -> [SettingsPlace] {
        SettingsRules.places.filter { values[$0] != other.values[$0] }
    }

    /// `values` can differ in the address of the JSON Schema, which is no setting.
    public static func == (first: Self, second: Self) -> Bool {
        (first.runtime, first.appearance, first.loupe, first.asksChromiumApps)
            == (second.runtime, second.appearance, second.loupe, second.asksChromiumApps)
    }
}

/// The settings that decide what the keys do. Every key has one job here, and every number is in its range.
public struct RuntimeSettings: Equatable, Sendable {
    public internal(set) var shortcuts: ActivationShortcuts
    /// Pauses and resumes Arpino.
    public internal(set) var pauseShortcut: KeyChord
    public internal(set) var gridKeys: GridKeyMatrix
    public internal(set) var actionKeys: ActionKeys
    /// Nil if no key drags.
    public internal(set) var dragControl: DragControl?
    /// Repeats the last click of Continuous Grid.
    public internal(set) var repeatKey: String
    public internal(set) var nudge: NudgeSettings
    public internal(set) var freeMode: FreeModeSettings
    /// Guided: Arpino looks for a control at the chosen spot and suggests it.
    public internal(set) var isGuided: Bool
    /// The pointer goes by itself to the only control in a chosen cell.
    public internal(set) var movesToOnlyControl: Bool

    /// The confirm key clicks in Free Mode too, and then closes the mode. Nil if it is the key of the left button
    /// there.
    var clickAndExitKey: String? {
        let key = actionKeys[.confirm]
        return key == freeMode.keys[.button(.primary)] ? nil : key
    }
}

/// The enlarged view of a chosen cell.
public struct LoupeSettings: Equatable, Sendable {
    public let isOn: Bool
    public let magnification: Double
}

// MARK: - From the values

private struct CheckedValues {
    let values: JSONValue

    func value<Value>(at place: SettingsPlace, _ read: (JSONValue) -> Value?) -> Value {
        guard let value = values[place].flatMap(read) else {
            preconditionFailure("\(place) has passed its check, so it has a value of its type")
        }
        return value
    }

    func number(_ place: SettingsPlace) -> Double { value(at: place, \.number) }
    func whole(_ place: SettingsPlace) -> Int { Int(number(place)) }
    func text(_ place: SettingsPlace) -> String { value(at: place, \.text) }
    func isTrue(_ place: SettingsPlace) -> Bool { value(at: place, \.isTrue) }
    func colors(_ place: SettingsPlace) -> [OverlayColor: String] {
        OverlayColor.allCases.reduce(into: [:]) { $0[$1] = values[place.appending($1.rawValue)]?.text }
    }
}

private extension JSONValue {
    var number: Double? { if case .number(let number) = self { Double("\(number)") } else { nil } }
    var text: String? { if case .string(let text) = self { text } else { nil } }
    var isTrue: Bool? { if case .boolean(let isTrue) = self { isTrue } else { nil } }
    var shortcut: ActivationShortcut? { text.flatMap { try? ActivationShortcut(text: $0) } }
    var gridKeys: GridKeyMatrix? {
        guard case .array(let rows) = self else { return nil }
        return GridKeyMatrix(rows.map { ($0.text ?? "").split(separator: " ").map(String.init) })
    }
}

private extension RuntimeSettings {
    init(_ checked: CheckedValues) {
        let closeAfter = checked.number("freeMode.closeAfterSeconds")
        self.init(
            shortcuts: ActivationShortcuts(
                grid: checked.value(at: "shortcuts.grid", \.shortcut),
                quickMode: checked.values["shortcuts.quickMode"]?.shortcut,
                freeMode: checked.values["shortcuts.freeMode"]?.shortcut),
            pauseShortcut: checked.value(at: "shortcuts.pause") { $0.shortcut?.chord },
            gridKeys: checked.value(at: "grid.keys", \.gridKeys),
            actionKeys: ActionKeys { checked.text($0.settingsPlace) },
            dragControl: checked.values["drag.key"]?.text.map {
                DragControl(key: $0, gesture: checked.value(at: "drag.gesture") {
                    $0.text.flatMap(DragControl.Gesture.init)
                })
            },
            repeatKey: checked.text("grid.repeatKey"),
            nudge: NudgeSettings(
                step: checked.whole("nudge.step"), lettersAreOn: checked.isTrue("nudge.wasd"),
                holdMilliseconds: checked.whole("nudge.holdMilliseconds")),
            freeMode: FreeModeSettings(
                keys: FreeModeKeys { checked.text($0.settingsPlace) },
                pointerSpeed: checked.number("freeMode.speed"),
                easeInMilliseconds: checked.number("freeMode.easeInMilliseconds"),
                scrollLines: checked.whole("freeMode.scrollLines"),
                scrollSpeed: checked.number("freeMode.scrollSpeed"),
                autoOffSeconds: closeAfter > 0 ? closeAfter : nil),
            isGuided: checked.isTrue("controls.guided"),
            movesToOnlyControl: checked.isTrue("controls.moveToOnlyControl"))
    }
}

private extension OverlayAppearance {
    init(_ checked: CheckedValues) {
        self.init(
            colorway: checked.value(at: "appearance.colorway") { $0.text.flatMap(Colorway.init) },
            opacity: checked.number("appearance.opacity"),
            isTranslucent: checked.isTrue("appearance.translucent"),
            showsHints: checked.isTrue("appearance.hints"),
            isAnimated: checked.isTrue("appearance.animations"),
            hasEdgeGlow: checked.isTrue("appearance.edgeGlow"),
            fontSize: checked.number("appearance.fontSize"),
            markSize: checked.number("appearance.markSize"),
            markLineWidth: checked.number("appearance.markLineWidth"),
            standard: Look(
                lineWidth: checked.number("appearance.lineWidth"),
                cellLineWidth: checked.number("appearance.cellLineWidth"),
                colors: checked.colors("appearance.colors")),
            highContrast: Look(
                lineWidth: checked.number("appearance.highContrast.lineWidth"),
                cellLineWidth: checked.number("appearance.highContrast.cellLineWidth"),
                colors: checked.colors("appearance.highContrast.colors")))
    }
}
