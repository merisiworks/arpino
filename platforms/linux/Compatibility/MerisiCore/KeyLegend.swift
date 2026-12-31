import Foundation

/// What is printed on each key of the keyboard in use.
///
/// Arpino identifies keys by where they sit, using the names of a US keyboard
/// ("A", "Semicolon"). That is what routing, configuration and the grid's
/// shape use, and it never changes with the layout: the grid stays on the
/// same physical keys for everyone. A legend only changes what a key is
/// *called* on screen, so a French keyboard shows "Q" where a US one shows
/// "A", and what a key types into Quick Mode's name search.
///
/// A legend never decides which key was pressed or where a click lands. It
/// affects handling in one place only: while a name search is open, a key
/// that types a letter or digit here is taken as search text. Every key that
/// was taken as text on a US keyboard is still taken, so no key that used to
/// stay with Arpino reaches the app instead.
public struct KeyLegend: Equatable, Sendable {
    /// Names of the keys that print a character, in US positions.
    public static let printableKeys: [String] =
        "A B C D E F G H I J K L M N O P Q R S T U V W X Y Z 0 1 2 3 4 5 6 7 8 9 Semicolon Quote Comma Period Slash Backslash LeftBracket RightBracket Minus Equal Grave"
            .split(separator: " ").map(String.init)

    private static let printableKeySet = Set(printableKeys)

    /// What each key types into a search on a US keyboard, worked out once so
    /// the input path only reads a table.
    private static let unitedStatesTyped: [String: String] = Dictionary(
        uniqueKeysWithValues: printableKeys.compactMap { key in
            searchCharacter(from: unitedStatesGlyph(forKey: key)).map { (key, $0) }
        })

    /// The US legend: every key shows its own US character.
    public static let unitedStates = KeyLegend(shown: [:], typed: [:])

    /// Key name to the text shown for it, for keys that differ from US.
    private let shown: [String: String]
    /// Key name to the one lowercase letter or digit it types in a search.
    private let typed: [String: String]

    private init(shown: [String: String], typed: [String: String]) {
        self.shown = shown
        self.typed = typed
    }

    /// What a US keyboard prints on `key`. Letters and digits name themselves.
    public static func unitedStatesGlyph(forKey key: String) -> String {
        switch key {
        case "Semicolon": ";"
        case "Quote": "'"
        case "Comma": ","
        case "Period": "."
        case "Slash": "/"
        case "Backslash": "\\"
        case "LeftBracket": "["
        case "RightBracket": "]"
        case "Minus": "-"
        case "Equal": "="
        case "Grave": "`"
        default: key
        }
    }

    /// Builds a legend from what a layout produces for each printable key:
    /// `characters` unshifted and `shiftedCharacters` with Shift held. Keys
    /// the layout leaves out keep their US character.
    ///
    /// A letter key is shown as its capital, as key caps print it. A key is a
    /// letter key when Shift gives the capital of what it types alone, so a
    /// German "ö" shows "Ö" while a French "é", whose Shift gives "2", stays
    /// "é". Without shifted characters only A to Z are capitalized.
    ///
    /// Two keys must never be shown with the same text, or a label could not
    /// say which key to press. Where capitals would make two keys look alike
    /// (Turkish dotted and dotless i) both keep their own form, and a legend
    /// that is still ambiguous is refused whole in favor of the US legend,
    /// which never is.
    public static func make(
        characters: [String: String],
        shiftedCharacters: [String: String] = [:]
    ) -> KeyLegend {
        var raw: [String: String] = [:]
        for key in printableKeys {
            let produced = characters[key].flatMap(singleVisibleCharacter)
            raw[key] = produced ?? unitedStatesGlyph(forKey: key).lowercased()
        }
        var capital: [String: String] = [:]
        for (key, character) in raw {
            let upper = character.uppercased()
            let isPlainLetter = character.unicodeScalars.count == 1
                && ("a"..."z").contains(character.unicodeScalars.first!)
            let shiftGivesCapital = shiftedCharacters[key].map { $0 == upper && upper != character }
            let capitalize = upper.count == 1 && (shiftGivesCapital ?? isPlainLetter)
            capital[key] = capitalize ? upper : character
        }
        let clashing = Set(Dictionary(grouping: capital.keys, by: { capital[$0]! })
            .values.filter { $0.count > 1 }.flatMap { $0 })
        var shown: [String: String] = [:]
        for key in printableKeys {
            shown[key] = clashing.contains(key) ? raw[key]! : capital[key]!
        }
        guard Set(shown.values).count == printableKeys.count else { return .unitedStates }

        var typed: [String: String] = [:]
        for key in printableKeys {
            if let character = searchCharacter(from: raw[key]!) { typed[key] = character }
        }
        // Keep only what differs from US, so the US legend compares equal
        // however it was built.
        let differing = shown.filter { $0.value != unitedStatesGlyph(forKey: $0.key) }
        if differing.isEmpty && typed == unitedStatesTyped { return .unitedStates }
        return KeyLegend(shown: differing, typed: typed)
    }

    /// The text shown for `key`. A key that prints nothing (Space, Return,
    /// the arrows) is not in a legend and is returned unchanged.
    public func glyph(forKey key: String) -> String {
        shown[key] ?? Self.unitedStatesGlyph(forKey: key)
    }

    /// The letter or digit `key` types into a name search, or nil when it
    /// types neither. Accented letters type their plain letter, which is how
    /// names are compared.
    public func searchCharacter(forKey key: String) -> String? {
        guard Self.printableKeySet.contains(key) else { return nil }
        if shown.isEmpty && typed.isEmpty { return Self.unitedStatesTyped[key] }
        return typed[key]
    }

    private static func singleVisibleCharacter(_ text: String) -> String? {
        guard text.count == 1, let scalar = text.unicodeScalars.first,
              // A lone accent would fuse with the label drawn before it.
              scalar.properties.generalCategory != .nonspacingMark,
              scalar.properties.generalCategory != .spacingMark,
              scalar.properties.generalCategory != .enclosingMark,
              text.unicodeScalars.allSatisfy({ !$0.properties.isWhitespace
                  && $0.properties.generalCategory != .control
                  && $0.properties.generalCategory != .format
                  && $0.properties.generalCategory != .privateUse
                  && $0.properties.generalCategory != .unassigned }),
              scalar.value >= 0x21
        else { return nil }
        return text
    }

    private static func searchCharacter(from character: String) -> String? {
        let plain = character.folding(
            options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        guard plain.unicodeScalars.count == 1, let scalar = plain.unicodeScalars.first,
              ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
        else { return nil }
        return plain
    }
}

/// The legend of the keyboard in use on this computer. The platform layer
/// installs it at launch and whenever the person changes keyboard layout.
/// Until then, and in tests, it is the US legend.
public enum KeyLegends {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var installed = KeyLegend.unitedStates

    public static var current: KeyLegend {
        lock.withLock { installed }
    }

    /// Returns true when the legend changed.
    @discardableResult
    public static func install(_ legend: KeyLegend) -> Bool {
        lock.withLock {
            guard installed != legend else { return false }
            installed = legend
            return true
        }
    }

    /// The text shown for `key` on the keyboard in use.
    public static func glyph(forKey key: String) -> String {
        current.glyph(forKey: key)
    }
}
