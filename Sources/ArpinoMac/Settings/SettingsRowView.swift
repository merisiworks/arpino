import ArpinoCore
import SwiftUI

/// With one width for all titles, the controls of a group stand below each other.
private let titleWidth: CGFloat = 130

/// One setting of the window with its control.
struct SettingsRowView: View {
    let row: SettingsRow
    let editor: SettingsEditor

    var body: some View {
        switch row.control {
        case .onOff: Toggle(checkboxTitle, isOn: editor.isOn(row))
        case .number(let style): NumberRow(row: row, style: style, editor: editor)
        case .key:
            Named(row.title, width: titleWidth) {
                KeyButton(slot: .setting(row.place), name: row.title, editor: editor)
            }
        case .gridKeys: GridKeysPicture(editor: editor)
        case .shortcut(let choice, let shortcut):
            Named(row.title, width: titleWidth) {
                ShortcutControls(row: row, choice: choice, current: shortcut(editor.store.settings), editor: editor)
            }
            if row.place == SettingsRow.pause.place, editor.pauseKeysAreTaken { Refusal(text: Self.pauseKeysAreTaken) }
            if editor.locksTheScreen(shortcut(editor.store.settings)) { Refusal(text: Self.keysLockTheMac) }
        case .drag: Named(row.title, width: titleWidth) { DragControls(row: row, editor: editor) }
        // The panes General and Appearance draw these.
        case .choice, .colors: EmptyView()
        }
    }

    static let pauseKeysAreTaken = "Another app has taken these keys. They still pause Arpino, but they don't resume "
        + "it. Record other ones, or use Arpino's menu."
    static let keysLockTheMac = "With this keyboard layout, these keys lock your Mac, so Arpino leaves them alone. "
        + "Record other ones."

    /// This one names keys, and they have other names on other keyboards.
    private var checkboxTitle: String {
        guard row.place == SettingsRow.letterNudge.place else { return row.title }
        let keys = ["W", "A", "S", "D"].map(editor.name(of:)).joined(separator: ", ")
        return "\(keys) nudge too, while you hold a click key"
    }
}

/// Controls with their name in front. VoiceOver takes the name from each control.
struct Named<Controls: View>: View {
    private let name: String
    private let width: CGFloat?
    private let controls: Controls

    init(_ name: String, width: CGFloat? = nil, @ViewBuilder controls: () -> Controls) {
        self.name = name
        self.width = width
        self.controls = controls()
    }

    var body: some View {
        HStack {
            Text(name).frame(width: width, alignment: .leading).accessibilityHidden(true)
            controls.labelsHidden()
        }
    }
}

// MARK: - Numbers

/// A number: a field with arrows, or a field with a slider.
struct NumberRow: View {
    let row: SettingsRow
    let style: NumberStyle
    let editor: SettingsEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let range = style.slider {
                Text(row.title).accessibilityHidden(true)
                HStack(spacing: 10) {
                    slider(range)
                    field(width: 52)
                    unit.frame(width: 20, alignment: .leading)
                }
            } else {
                Named(row.title, width: titleWidth) {
                    field(width: 70)
                    Stepper(row.title, onIncrement: { step(up: true) }, onDecrement: { step(up: false) })
                        .accessibilityValue(spokenValue)
                    unit
                }
            }
            if let refusal = editor.refusal(at: row.place) { Refusal(text: refusal) }
        }
    }

    /// VoiceOver reads it with the name of the field.
    private var unit: some View { Text(style.unit).foregroundStyle(.secondary).accessibilityHidden(true) }

    private var spokenValue: String {
        "\(style.text(editor.value(at: row.place), locale: editor.locale)) \(style.unit)"
    }

    private func slider(_ range: ClosedRange<Double>) -> some View {
        Slider(value: Binding(
            get: { min(max(style.shown(editor.value(at: row.place)), range.lowerBound), range.upperBound) },
            set: { editor.slide(to: values(style.value(near: $0)), in: row) }
        ), in: range, onEditingChanged: { if !$0 { editor.takeSlider() } })
            .accessibilityLabel(row.title)
            .accessibilityValue(spokenValue)
    }

    private func field(width: CGFloat) -> some View {
        SettingsTextField(name: "\(row.title), \(style.unit)", editor: editor, field: SettingsField(
            places: [row.place] + (cellLines.map { [$0.place] } ?? []), change: row.change,
            text: style.text(editor.value(at: row.place), locale: editor.locale), take: take))
            .frame(width: width)
    }

    /// Nothing happens at the ends of what the file accepts.
    private func step(up: Bool) {
        editor.finishStep()
        _ = editor.save(values(style.value(after: editor.value(at: row.place), up: up)), name: row.change)
    }

    private func take(_ text: String, seen: SeenValues) -> String? {
        guard let value = style.value(of: text, locale: editor.locale) else {
            let example = style.text(ArpinoSettings.defaults.values[row.place], locale: editor.locale)
            return "Enter a number, such as \(example)."
        }
        return editor.save(values(value), seen: seen, name: row.change).map { refusal in
            // The sentence of the file would name 0.1 and 1, and not 10 and 100.
            guard style.factor != 1, let range = style.slider else { return refusal }
            return "Must be a number from \(Int(range.lowerBound)) to \(Int(range.upperBound))."
        }
    }

    /// With the border, the lines between the cells become thicker or thinner too.
    private var cellLines: (look: OverlayLook, place: SettingsPlace, widest: Double)? {
        switch row.place {
        case SettingsRow.lineWidth(in: .standard).place: (.standard, "appearance.cellLineWidth", 10)
        case SettingsRow.lineWidth(in: .highContrast).place:
            (.highContrast, "appearance.highContrast.cellLineWidth", 12)
        default: nil
        }
    }

    private func values(_ value: JSONValue) -> [SettingsPlace: JSONValue] {
        guard let cellLines else { return [row.place: value] }
        let old = editor.store.settings.appearance[cellLines.look]
        let width = (style.shown(value) * old.cellLineWidth / old.lineWidth * 100).rounded() / 100
        return [row.place: value, cellLines.place: JSONValue(min(max(width, 0.01), cellLines.widest))]
    }
}

/// A text field. Its text counts with Return, or when the person goes on to something else.
struct SettingsTextField: View {
    let name: String
    let editor: SettingsEditor
    let field: SettingsField
    @FocusState private var hasFocus: Bool

    var body: some View {
        TextField(name, text: Binding(get: { editor.text(in: field) }, set: { editor.type($0, in: field) }))
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .focused($hasFocus)
            .onSubmit { editor.takeText(at: field.place) }
            .onChange(of: hasFocus) { if !hasFocus { editor.takeText(at: field.place) } }
            .accessibilityLabel(name)
            .accessibilityIdentifier(field.place.description)
    }
}

// MARK: - Keys

/// A key. After a click on it, the next key press takes its place.
private struct KeyButton: View {
    let slot: KeySlot
    let name: String
    let editor: SettingsEditor
    /// What it shows instead of the key.
    var title: String?
    var width: CGFloat = 110

    var body: some View {
        let isRecording = editor.recording == slot
        let key = slot.text(in: editor.store.settings).map(editor.name(of:)) ?? "Off"
        Button { editor.startRecording(slot) } label: {
            Text(isRecording ? (width < 100 ? "…" : "Press a key…") : title ?? key)
                .foregroundStyle(isRecording ? AnyShapeStyle(.tint) : AnyShapeStyle(.foreground))
                .frame(width: width)
        }
        .accessibilityLabel(name)
        .accessibilityValue(isRecording ? "Press a key" : title == nil ? key : "")
        .accessibilityHint("Records another key")
        .accessibilityIdentifier(identifier)
    }

    private var identifier: String {
        if case .gridKey(let index) = slot { "\(slot.place).\(index)" } else { slot.place.description }
    }
}

/// The 16 grid keys in the order of the grid.
private struct GridKeysPicture: View {
    let editor: SettingsEditor

    var body: some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(0..<4, id: \.self) { row in
                GridRow {
                    ForEach(0..<4, id: \.self) { column in
                        KeyButton(slot: .gridKey(4 * row + column),
                                  name: "Grid key, row \(row + 1), column \(column + 1)", editor: editor, width: 36)
                    }
                }
            }
        }
    }
}

/// The menu with the taps, and the button that records a key shortcut.
private struct ShortcutControls: View {
    let row: SettingsRow
    let choice: SettingsRow.ShortcutChoice
    let current: ActivationShortcut?
    let editor: SettingsEditor

    private static let taps = ActivationGestureTap.allCases.flatMap { tap in
        ActivationGestureModifier.allCases.map {
            ActivationShortcut.tap(ModifierActivationGesture(modifier: $0, tap: tap))
        }
    }

    var body: some View {
        Group {
            if choice == .keys {
                Text(editor.words(for: row)).accessibilityLabel(row.title).accessibilityValue(editor.words(for: row))
            } else {
                menu
            }
        }
        .frame(width: 270, alignment: .leading)
        KeyButton(slot: .setting(row.place), name: "Record a shortcut for \(row.title)", editor: editor,
                  title: "Record Shortcut", width: 120)
    }

    private var menu: some View {
        Picker(row.title, selection: Binding(get: { current }, set: choose)) {
            if let current, current.tap == nil { Text(editor.words(for: row)).tag(Optional(current)) }
            ForEach(Self.taps, id: \.self) { Text($0.label).tag(Optional($0)) }
            if choice == .keysOrTapOrOff { Text("Off").tag(ActivationShortcut?.none) }
        }
        .accessibilityIdentifier("\(row.place).menu")
    }

    private func choose(_ shortcut: ActivationShortcut?) {
        if let shortcut {
            editor.give(shortcut.text, to: .setting(row.place))
        } else {
            editor.change([row.place: .null], in: row)
        }
    }
}

/// The key that drags, and what a tap or a hold of it does.
private struct DragControls: View {
    let row: SettingsRow
    let editor: SettingsEditor

    var body: some View {
        KeyButton(slot: .setting("drag.key"), name: row.title, editor: editor)
        Picker("Drag gesture", selection: Binding(
            get: { editor.store.settings.runtime.dragControl?.gesture }, set: choose
        )) {
            ForEach(DragControl.Gesture.allCases, id: \.self) { Text($0.words).tag(Optional($0)) }
            Text("Off").tag(DragControl.Gesture?.none)
        }
        .accessibilityIdentifier("drag.gesture")
        .frame(width: 230)
    }

    private func choose(_ gesture: DragControl.Gesture?) {
        guard let gesture else { return editor.change(["drag": .null], in: row) }
        // Without a key, the default one comes back.
        let key = editor.store.settings.key(at: "drag.key") ?? ArpinoSettings.defaults.key(at: "drag.key") ?? ""
        editor.change(["drag": ["key": .string(key), "gesture": .string(gesture.rawValue)]], in: row)
    }
}
