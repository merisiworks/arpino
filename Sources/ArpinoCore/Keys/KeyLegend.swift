import Foundation

/// What is printed on the keys of the keyboard in use.
///
/// Arpino names a key by its place: "A" and "Semicolon" are the keys that print "A" and ";" on a US keyboard. The
/// settings file and everything that handles keys use these names, so the grid stays on the same keys with every
/// layout. A legend gives only the text for a key on the screen, such as "Q" for "A" on a French keyboard, and what
/// the key types into a search by name.
public struct KeyLegend: Equatable, Sendable {
    /// All keys that print a character, with the character of a US keyboard.
    private static let unitedStatesKeys: [String: String] = [
        "Semicolon": ";", "Quote": "'", "Comma": ",", "Period": ".", "Slash": "/", "Backslash": "\\",
        "LeftBracket": "[", "RightBracket": "]", "Minus": "-", "Equal": "=", "Grave": "`",
    ].merging("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map { (String($0), String($0)) }) { $1 }
    /// These type the same with every layout and every modifier.
    private static let keypad = Dictionary(uniqueKeysWithValues: (0...9).map { ("Keypad\($0)", "\($0)") })

    /// The keys that every keyboard has. Labels and names on the screen use only these.
    public static let printableKeys = unitedStatesKeys.keys.sorted()
    /// The keys that only some keyboards have. They can type too: on a Hungarian keyboard, one of them has the 0.
    public static let extraKeys = ["Section", "Yen", "Underscore"]
    /// Each set of modifiers that can give a key another character. Command and Control type nothing.
    public static let levels: [Set<KeyModifier>] = [[], [.shift], [.option], [.shift, .option]]

    /// The legend until the layout is known, and after an error. Nobody knows then what a key types with Option.
    public static let unitedStates = KeyLegend(shown: unitedStatesKeys, typed: [
        []: unitedStatesKeys, [.shift]: unitedStatesKeys.filter { $0.value.allSatisfy(\.isLetter) },
    ])

    private let shown: [String: String]
    /// The letters and digits that the keys type, for each of the `levels` that is known.
    private let searched: [Set<KeyModifier>: [String: String]]
    /// The same without the keys.
    private let searchedLetters: Set<Unicode.Scalar>

    private init(shown: [String: String], typed: [Set<KeyModifier>: [String: String]]) {
        self.shown = shown
        searched = typed.mapValues { characters in
            characters.mapValues(QuickModeSearch.lettersAndDigits(in:)).filter { !$0.value.isEmpty }
                .merging(Self.keypad) { $1 }
        }
        searchedLetters = Set(searched.values.flatMap { $0.values.flatMap(\.unicodeScalars) })
    }

    /// The legend of a layout, from what each key types on each of the `levels`. A key that types nothing visible keeps
    /// its US character. A label must say which key to press, so with a layout that prints the same on two keys, all
    /// keys keep their US names. A layout without any text gives the US legend.
    public static func make(_ typed: [Set<KeyModifier>: [String: String]]) -> KeyLegend {
        let visible = typed[[], default: [:]].filter { isVisible($0.value) }
        guard !visible.isEmpty else { return .unitedStates }
        let plain = unitedStatesKeys.mapValues { $0.lowercased() }
            .merging(visible.filter { unitedStatesKeys[$0.key] != nil }) { $1 }
        // A letter key shows its capital, as the key itself does. The "é" of a French keyboard stays small, because
        // Shift gives "2" there.
        let capitals = plain.mapValues { $0.uppercased() }
            .filter { visible[$0.key] == nil || typed[[.shift]]?[$0.key] == $0.value }
        let shown = plain.merging(capitals) { $1 }
        return KeyLegend(
            shown: Set(shown.values).count == shown.count ? shown : unitedStatesKeys,
            typed: typed.merging([[]: plain.merging(visible) { $1 }]) { $1 })
    }

    /// The text for a key on the screen. A key that prints no character, such as Space, keeps its name.
    public func glyph(forKey key: String) -> String { shown[key] ?? key }

    /// What a key types into a search by name: a digit or a letter without its accent. It can be two letters, such as
    /// "ss" for "ß". On a French keyboard, the key with "é" types "2" with Shift.
    func searchText(forKey key: String, with modifiers: Set<KeyModifier> = []) -> String? {
        let level = modifiers.intersection([.shift, .option])
        return (searched[level] ?? searched[[], default: [:]])[key]
    }

    /// Whether the keys type a letter or a digit of this name, as the search by name compares it.
    func typesPart(of name: String) -> Bool { name.unicodeScalars.contains(where: searchedLetters.contains) }

    private static func isVisible(_ text: String) -> Bool {
        guard text.count == 1, let first = text.unicodeScalars.first else { return false }
        return switch first.properties.generalCategory {
        case .control, .format, .privateUse, .surrogate, .unassigned: false
        case .spaceSeparator, .lineSeparator, .paragraphSeparator: false
        // An accent alone would join the text before it.
        case .nonspacingMark, .spacingMark, .enclosingMark: false
        default: true
        }
    }
}

/// The legend of the keyboard in use. The Mac side installs it at launch and when the person changes the layout.
public enum KeyLegends {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed = KeyLegend.unitedStates

    public static var current: KeyLegend { lock.withLock { installed } }

    /// Returns whether the legend has changed.
    @discardableResult
    public static func install(_ legend: KeyLegend) -> Bool {
        lock.withLock {
            defer { installed = legend }
            return installed != legend
        }
    }

    /// What Arpino calls this key on screen. That is what the keyboard in use prints on it, or a name if it prints
    /// nothing.
    public static func name(of key: String) -> String {
        switch key {
        case "PageUp": "Page Up"
        case "PageDown": "Page Down"
        case "ArrowUp": "Up Arrow"
        case "ArrowDown": "Down Arrow"
        case "ArrowLeft": "Left Arrow"
        case "ArrowRight": "Right Arrow"
        default: current.glyph(forKey: key)
        }
    }
}
