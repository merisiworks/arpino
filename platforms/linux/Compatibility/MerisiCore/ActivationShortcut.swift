import Foundation

private struct ActivationShortcutBinding: Decodable {
    let key: String?
    let modifiers: [String]?
    let trigger: String
    /// Present only on a typed modifier gesture; never a physical key name.
    let modifier: String?

    var chord: InputChord? {
        guard trigger == "press", modifier == nil, let key, let modifiers,
              Set(modifiers).count == modifiers.count else { return nil }
        let decoded = modifiers.compactMap(PortableModifier.init(rawValue:))
        guard decoded.count == modifiers.count else { return nil }
        return InputChord(physicalKey: key, modifiers: Set(decoded))
    }

    var gesture: ModifierActivationGesture? {
        guard key == nil, modifiers == nil,
              let tap = ActivationGestureTap(rawValue: trigger),
              let side = modifier.flatMap(ActivationGestureModifier.init(rawValue:)) else { return nil }
        return ModifierActivationGesture(modifier: side, tap: tap)
    }

    var isGesture: Bool { ActivationGestureTap(rawValue: trigger) != nil }
}

private struct ActivationShortcutDocument: Decodable {
    let activation: ActivationShortcutBinding
    let windowActivation: ActivationShortcutBinding?
    let quickActivation: ActivationShortcutBinding?
    let dialogActivation: ActivationShortcutBinding?
    let pauseToggle: ActivationShortcutBinding?
}

/// Only key names emitted by the production MacInputEventAdapter are admitted.
/// A rejected source retains the previously accepted runtime snapshot.
public enum ActivationShortcut: Sendable {
    public static let `default` = InputChord(
        physicalKey: "Space", modifiers: [.meta, .shift]
    )

    public static let windowDefault = InputChord(
        physicalKey: "Space", modifiers: [.meta, .shift, .alt]
    )

    public static let quickDefault = InputChord(
        physicalKey: "Space", modifiers: [.meta, .control, .shift]
    )

    public static let pauseToggleDefault = InputChord(physicalKey: "P", modifiers: [.control, .alt, .meta])
    public static let dialogDefault = InputChord(
        physicalKey: "D", modifiers: [.control, .shift, .meta]
    )

    private static let supportedKeys: Set<String> = Set(
        "A S D F G H J K L Q W E R T Y U O N P Z X C V I M B 0 1 2 3 4 5 6 7 8 9 F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 Space Semicolon LeftBracket RightBracket Minus Equal Grave Quote Delete Tab Comma Period Slash ArrowUp ArrowDown ArrowLeft ArrowRight".split(separator: " ").map(String.init)
    )

    public static func isSupported(_ chord: InputChord) -> Bool {
        // Fn must not turn a one-modifier or reserved system chord into an
        // apparently safe binding. AppKit may report it alongside the chord.
        let modifiers = chord.modifiers.subtracting([.function])
        guard supportedKeys.contains(chord.physicalKey),
              modifiers.count >= 2,
              modifiers.contains(.meta) || modifiers.contains(.control),
              chord.physicalKey != "Tab",
              chord.physicalKey != "Delete",
              !(chord.physicalKey == "Comma" && modifiers == [.meta]),
              !(chord.physicalKey == "Q" && (
                  modifiers.isSuperset(of: [.meta, .shift]) ||
                  modifiers.isSuperset(of: [.meta, .control])
              )),
              !(chord.physicalKey == "Escape" && modifiers.isSuperset(of: [.meta, .alt])),
              !(["3", "4", "5"].contains(chord.physicalKey) &&
                modifiers.isSuperset(of: [.meta, .shift]))
        else { return false }
        // Command + Space and Control + Space are system input-source/search
        // conventions. The packaged Command + Shift + Space remains admitted.
        if chord.physicalKey == "Space" && modifiers.isSuperset(of: [.meta, .alt]),
           modifiers != [.meta, .shift, .alt] {
            return false
        }
        if chord.physicalKey == "Space" && modifiers == [.meta, .control] {
            return false
        }
        return true
    }

    public static func label(for chord: InputChord) -> String {
        if chord == `default` { return "⌘⇧Space" }
        let modifiers: [(PortableModifier, String)] = [
            (.function, "fn"), (.control, "⌃"), (.alt, "⌥"),
            (.shift, "⇧"), (.meta, "⌘")
        ]
        let prefix = modifiers.compactMap { chord.modifiers.contains($0.0) ? $0.1 : nil }
            .joined()
        let key: String = switch chord.physicalKey {
        case "Space": "Space"
        case "ArrowUp": "↑"
        case "ArrowDown": "↓"
        case "ArrowLeft": "←"
        case "ArrowRight": "→"
        default: KeyLegends.glyph(forKey: chord.physicalKey)
        }
        return prefix + key
    }
}

/// One accepted Settings value containing all four opening shortcuts.
public struct ActivationShortcuts: Equatable, Sendable {
    /// For a mode bound to a gesture, its chord is the inactive packaged
    /// default so equal choices always compare equal.
    public let display: InputChord
    public let window: InputChord
    public let quick: InputChord
    public let dialog: InputChord
    public let gestures: ActivationGestureBindings

    public init(display: InputChord = ActivationShortcut.default,
                window: InputChord = ActivationShortcut.windowDefault,
                quick: InputChord = ActivationShortcut.quickDefault,
                dialog: InputChord = ActivationShortcut.dialogDefault,
                gestures: ActivationGestureBindings = .none) {
        self.display = gestures.display == nil ? display : ActivationShortcut.default
        self.window = gestures.window == nil ? window : ActivationShortcut.windowDefault
        self.quick = gestures.quick == nil ? quick : ActivationShortcut.quickDefault
        self.dialog = gestures.dialog == nil ? dialog : ActivationShortcut.dialogDefault
        self.gestures = gestures
    }

    /// Chords that actually open a mode; a gesture-bound mode has none.
    public var activeChords: [InputChord] {
        [(display, gestures.display), (window, gestures.window),
         (quick, gestures.quick), (dialog, gestures.dialog)].compactMap { $0.1 == nil ? $0.0 : nil }
    }

    /// The effective opening binding's user-facing name: the exact gesture
    /// (side and single/double) or the chord, never an inactive chord.
    public func label(for mode: ActivationGestureBindings.Mode) -> String {
        switch mode {
        case .display: gestures.display?.label ?? ActivationShortcut.label(for: display)
        case .window: gestures.window?.label ?? ActivationShortcut.label(for: window)
        case .quick: gestures.quick?.label ?? ActivationShortcut.label(for: quick)
        case .dialog: gestures.dialog?.label ?? ActivationShortcut.label(for: dialog)
        }
    }

    /// What to do to open a mode, as an instruction.
    public func instruction(for mode: ActivationGestureBindings.Mode) -> String {
        let gesture = switch mode {
        case .display: gestures.display
        case .window: gestures.window
        case .quick: gestures.quick
        case .dialog: gestures.dialog
        }
        return gesture?.instruction ?? "Press " + label(for: mode)
    }

    public var isValid: Bool {
        isValid(reserving: InputChord(physicalKey: "P", modifiers: [.control, .alt, .meta]))
    }

    public func isValid(reserving pause: InputChord) -> Bool {
        func overlaps(_ lhs: InputChord, _ rhs: InputChord) -> Bool {
            lhs.physicalKey == rhs.physicalKey &&
                lhs.modifiers.subtracting([.function]) == rhs.modifiers.subtracting([.function])
        }
        let chords = activeChords
        return gestures.isConflictFree &&
            chords.allSatisfy(ActivationShortcut.isSupported) &&
            chords.enumerated().allSatisfy { index, chord in
                !overlaps(chord, pause) && !chords.dropFirst(index + 1).contains { overlaps(chord, $0) }
            }
    }
}

public extension NormalizedConfiguration {
    func activationShortcuts() -> ActivationShortcuts? {
        guard let root = try? JSONDecoder().decode(ActivationShortcutDocument.self, from: canonicalJSON())
        else { return nil }
        var gestures = ActivationGestureBindings.none
        func resolve(_ binding: ActivationShortcutBinding?, fallback: InputChord,
                     gesture: WritableKeyPath<ActivationGestureBindings, ModifierActivationGesture?>) -> InputChord? {
            guard let binding else { return fallback }
            if binding.isGesture {
                guard let value = binding.gesture else { return nil }
                gestures[keyPath: gesture] = value
                return fallback
            }
            return binding.chord
        }
        guard let display = resolve(root.activation, fallback: ActivationShortcut.default, gesture: \.display),
              let window = resolve(root.windowActivation, fallback: ActivationShortcut.windowDefault, gesture: \.window),
              let quick = resolve(root.quickActivation, fallback: ActivationShortcut.quickDefault, gesture: \.quick),
              let dialog = resolve(root.dialogActivation, fallback: ActivationShortcut.dialogDefault, gesture: \.dialog)
        else { return nil }
        let bindings = ActivationShortcuts(display: display, window: window, quick: quick, dialog: dialog,
                                           gestures: gestures)
        if let pause = root.pauseToggle {
            guard let chord = pause.chord, bindings.isValid(reserving: chord) else { return nil }
        }
        return bindings.isValid ? bindings : nil
    }

    /// Validate this newly adopted binding without changing the existing
    /// schema-versus-runtime guard behavior of unrelated opening bindings.
    internal func hasValidDialogActivation() -> Bool {
        guard let root = try? JSONDecoder().decode(ActivationShortcutDocument.self, from: canonicalJSON()) else { return false }
        // Gesture bindings carry no chord; their admission, including the
        // same-modifier prefix conflict, is validated as one set.
        let anyGesture = [root.activation, root.windowActivation, root.quickActivation, root.dialogActivation]
            .contains { $0?.isGesture == true }
        if anyGesture { return activationShortcuts() != nil }
        let dialog = root.dialogActivation?.chord ?? ActivationShortcut.dialogDefault
        guard root.dialogActivation == nil || root.dialogActivation?.chord != nil,
              ActivationShortcut.isSupported(dialog) else { return false }
        let others = [root.activation.chord,
            root.windowActivation?.chord ?? ActivationShortcut.windowDefault,
            root.quickActivation?.chord ?? ActivationShortcut.quickDefault,
            root.pauseToggle?.chord ?? ActivationShortcut.pauseToggleDefault]
        return others.allSatisfy { other in
            guard let other else { return true }
            return other.physicalKey != dialog.physicalKey ||
                other.modifiers.subtracting([.function]) != dialog.modifiers.subtracting([.function])
        }
    }

    func activationShortcut() -> InputChord? { activationShortcuts()?.display }
    func windowActivationShortcut() -> InputChord? { activationShortcuts()?.window }
    func quickActivationShortcut() -> InputChord? { activationShortcuts()?.quick }
    func dialogActivationShortcut() -> InputChord? { activationShortcuts()?.dialog }

    /// The configured chord, or the default for a document without one. Other
    /// bindings have already reserved it against conflicts at admission.
    func pauseToggleShortcut() -> InputChord {
        let root = try? JSONDecoder().decode(ActivationShortcutDocument.self, from: canonicalJSON())
        return root?.pauseToggle?.chord ?? ActivationShortcut.pauseToggleDefault
    }

    /// The Settings editor may change exactly appearance and the four activation bindings.
    func isSettingsOnly(comparedTo baseline: NormalizedConfiguration) -> Bool {
        guard var candidateParser = ConfigurationJSONParser(data: canonicalJSON()),
              case .object(var candidate) = candidateParser.parseDocument(),
              var baselineParser = ConfigurationJSONParser(data: baseline.canonicalJSON()),
              case .object(var original) = baselineParser.parseDocument()
        else { return false }
        candidate.removeValue(forKey: "appearance")
        candidate.removeValue(forKey: "activation")
        candidate.removeValue(forKey: "windowActivation")
        candidate.removeValue(forKey: "quickActivation")
        candidate.removeValue(forKey: "dialogActivation")
        candidate.removeValue(forKey: "inOverlayActions")
        candidate.removeValue(forKey: "dragControl")
        original.removeValue(forKey: "appearance")
        original.removeValue(forKey: "activation")
        original.removeValue(forKey: "windowActivation")
        original.removeValue(forKey: "quickActivation")
        original.removeValue(forKey: "dialogActivation")
        original.removeValue(forKey: "inOverlayActions")
        original.removeValue(forKey: "dragControl")
        return ConfigurationJSONValue.object(candidate).canonicalJSON ==
            ConfigurationJSONValue.object(original).canonicalJSON
    }
}
