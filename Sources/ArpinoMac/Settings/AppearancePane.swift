import AppKit
import ArpinoCore
import SwiftUI

/// The look of the overlay, with a preview that follows every change.
struct AppearancePane: View {
    @Bindable var editor: SettingsEditor
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Appearance").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                ScrollView {
                    controls.disabled(editor.isLocked).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: 300)
            preview
        }
        .padding(24)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 18) {
            ColorwayPicker(editor: editor)
            Named("Look") {
                Picker("Look", selection: $editor.look) {
                    Text("Standard").tag(OverlayLook.standard)
                    Text("High Contrast").tag(OverlayLook.highContrast)
                }
                .pickerStyle(.segmented)
            }
            if editor.look == .highContrast { Note("Arpino uses it while Increase Contrast is on in macOS.") }
            SettingsBox(title: "Visibility and size") {
                row(.opacity)
                row(.lineWidth(in: editor.look))
                row(.labelSize)
            }
            SettingsBox(title: "Motion and effects") {
                row(.animations)
                if reducesMotion { Note("Reduce Motion is on in macOS, so nothing moves.") }
                row(.edgeGlow)
                // With Increase Contrast, nothing is blurred.
                if editor.look == .standard {
                    row(.translucency)
                    if reducesTransparency {
                        Note("Reduce Transparency is on in macOS, so nothing is blurred. To see less through the grid, "
                            + "raise Grid opacity.")
                    }
                }
                row(.hints)
            }
            SettingsBox(title: "Colors") {
                ForEach(ColorRole.allCases, id: \.self) { ColorRow(role: $0, look: editor.look, editor: editor) }
            }
            RestoreButton(group: .appearance, editor: editor)
            if let sentence = editor.sentence(in: .appearance) { Note(sentence) }
        }
    }

    private func row(_ row: SettingsRow) -> some View { SettingsRowView(row: row, editor: editor) }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return OverlayPreview(
            settings: editor.shownSettings, keyboardLayout: editor.keyboardLayout,
            macOS: SystemAppearance(
                highContrast: editor.look == .highContrast, reduceTransparency: reducesTransparency,
                reduceMotion: reducesMotion))
            .clipShape(shape)
            .overlay { shape.stroke(.quaternary) }
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The menu of the colorways. Each one shows its four colors.
private struct ColorwayPicker: View {
    let editor: SettingsEditor

    var body: some View {
        let appearance = editor.store.settings.appearance
        let isCustom = OverlayLook.allCases.contains { !appearance[$0].colors.isEmpty }
        Named(SettingsRow.colorway.title) {
            Picker(SettingsRow.colorway.title, selection: Binding(
                get: { isCustom ? nil : appearance.colorway }, set: { $0.map(editor.choose) }
            )) {
                if isCustom {
                    item("Custom") { appearance.color(of: $0, in: editor.look) }.tag(Colorway?.none)
                }
                ForEach(Colorway.allCases, id: \.self) { colorway in
                    item(colorway.name) { colorway.color(of: $0, in: editor.look) }.tag(Optional(colorway))
                }
            }
            .accessibilityIdentifier(SettingsRow.colorway.place.description)
        }
    }

    private func item(_ name: String, color: (OverlayColor) -> String) -> some View {
        Label { Text(name) } icon: { Image(nsImage: Self.swatches(ColorRole.allCases.map { color($0.parts[0]) })) }
            .labelStyle(.titleAndIcon)
    }

    /// One picture, because a menu shows nothing else beside its text.
    private static func swatches(_ colors: [String]) -> NSImage {
        NSImage(size: NSSize(width: 15 * colors.count - 3, height: 12), flipped: false) { _ in
            for (index, color) in colors.enumerated() {
                let square = NSBezierPath(
                    roundedRect: NSRect(x: 15 * index, y: 0, width: 12, height: 12).insetBy(dx: 0.5, dy: 0.5),
                    xRadius: 2, yRadius: 2)
                NSColor(themeColor: color).setFill()
                square.fill()
                NSColor.tertiaryLabelColor.setStroke()
                square.stroke()
            }
            return true
        }
    }
}

extension SettingsEditor {
    /// A colorway gives all colors, so the person's own ones go, and also those that are not saved yet.
    func choose(_ colorway: Colorway) {
        dropColors()
        change([
            "appearance.colorway": .string(colorway.rawValue), "appearance.colors": [:],
            "appearance.highContrast.colors": [:],
        ], in: .colorway)
    }
}

// MARK: - Colors

/// A color of the window. It stands for one or more parts of the overlay.
enum ColorRole: String, CaseIterable {
    case backdrop = "Backdrop"
    case structure = "Structure"
    case labels = "Labels"
    case selection = "Selection"

    var parts: [OverlayColor] {
        switch self {
        case .backdrop: [.backdrop]
        case .structure: [.border, .lines, .smallLines]
        case .labels: [.labels, .status]
        case .selection: [.selection]
        }
    }

    fileprivate func places(in look: OverlayLook) -> [SettingsPlace] {
        let colors = SettingsRow.colors(in: look).place
        return parts.map { SettingsPlace(stringLiteral: "\(colors).\($0.rawValue)") }
    }
}

/// A color with the color panel of macOS and a field for its text.
struct ColorRow: View {
    let role: ColorRole
    let look: OverlayLook
    let editor: SettingsEditor

    private var place: SettingsPlace { role.places(in: look)[0] }

    private var color: String {
        if case .string(let color)? = editor.value(at: place) { return color }
        return editor.store.settings.appearance.colorway.color(of: role.parts[0], in: look)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Named(role.rawValue) {
                Spacer()
                ColorPicker("\(role.rawValue) color", selection: Binding(
                    get: { Color(nsColor: NSColor(themeColor: color)) }, set: { pick(NSColor($0)) }
                ), supportsOpacity: true)
                SettingsTextField(name: "\(role.rawValue), color as text", editor: editor, field: SettingsField(
                    places: role.places(in: look), change: change, text: color, take: take))
                    .frame(width: 92)
            }
            if let refusal = editor.refusal(at: place) { Refusal(text: refusal) }
            if hasSeveralColors {
                let parts = role.parts.map(\.rawValue)
                    .formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
                Note("Your settings file gives these parts different colors: \(parts). A color that you choose here "
                    + "counts for all of them.")
            }
        }
    }

    /// The person has written a color for one part, and not the same for the others.
    private var hasSeveralColors: Bool {
        let own = editor.store.settings.appearance[look].colors
        return Set(role.parts.map { own[$0]?.uppercased() }).count > 1
    }

    private var change: String { "Change \(role.rawValue.capitalized) Color" }

    private func pick(_ new: NSColor) {
        guard let new = new.themeColor, new.uppercased() != color.uppercased() else { return }
        attempt(new)
        editor.takeColorsSoon()
    }

    private func take(_ text: String, seen: SeenValues) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard ThemeColor(text) != nil else { return "Enter a color, such as #22D3EE or #22D3EE80." }
        attempt(text, seen: seen)
        editor.takeColors()
        return nil
    }

    private func attempt(_ color: String, seen: SeenValues? = nil) {
        let values = role.places(in: look).map { ($0, JSONValue.string(color)) }
        editor.attempt(Dictionary(uniqueKeysWithValues: values), seen: seen, name: change, at: place)
    }
}

/// The settings file writes a color as "#22D3EE", or as "#22D3EE80" if it lets something through.
extension NSColor {
    /// The settings have checked the text already.
    convenience init(themeColor text: String) {
        let color = ThemeColor(text)
        self.init(srgbRed: color?.red ?? 0, green: color?.green ?? 0, blue: color?.blue ?? 0, alpha: color?.alpha ?? 1)
    }

    /// Nil for a pattern.
    var themeColor: String? {
        guard let color = usingColorSpace(.sRGB) else { return nil }
        // The panel can give a color that a screen shows and sRGB does not have.
        let parts = [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
            .map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return "#" + (parts[3] == 255 ? parts.dropLast() : parts).map { String(format: "%02X", $0) }.joined()
    }
}
