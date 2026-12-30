import Foundation

/// The search for a control by its name. It ignores case, spaces, accents and punctuation, so "saveas" finds "Save
/// As…".
public enum QuickModeSearch {
    static let startKey = "Slash"
    /// In UTF-16 units. A link on a web page often has a whole headline as its name, and some have 600.
    public static let maximumNameLength = 1_000
    /// The only kinds of controls whose name Arpino reads. The name of a link can be something that a person wrote,
    /// such as the subject of a message, but the page shows it to be chosen. The text of a field, a row or a menu item
    /// is content, so nobody asks for it.
    public static let namedRoles: Set<TargetControlRole> = [
        .button, .checkBox, .radioButton, .link, .popUpButton, .menuButton,
    ]

    // MARK: Keys

    /// What a key of the keyboard in use adds to the text. Nil if it types neither a letter nor a digit.
    static func text(forKey key: String, with modifiers: Set<KeyModifier>) -> String? {
        KeyLegends.current.searchText(forKey: key, with: modifiers)
    }

    /// Whether an open search keeps this key from the app and from every other meaning.
    ///
    /// The modifiers can make it a letter or a digit. Apart from that, these are all keys that type one alone, here or
    /// on a US keyboard. A French keyboard has "," at the place of a letter: that key adds no text to the search, but
    /// it does nothing else either.
    static func belongsToSearch(_ key: String, with modifiers: Set<KeyModifier> = []) -> Bool {
        text(forKey: key, with: modifiers) != nil || text(forKey: key, with: []) != nil
            || KeyLegend.unitedStates.searchText(forKey: key) != nil
    }

    // MARK: Names

    /// The name as the search compares it.
    static func fold(_ name: String) -> String {
#if DEBUG
        nameUseObserver?()
#endif
        return lettersAndDigits(in: name)
    }

    /// The letters and digits of a text, in lower case and without accents.
    ///
    /// Apart from a few signs behind Option, such as π, the keys type Latin letters only. A letter of another script
    /// stays in the text all the same, so "wifi" is a part of the name "Wi-Fiを切断", but not the whole name.
    static func lettersAndDigits(in text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.lazy.map(plainText(of:)).joined()
    }

    /// Latin letters that are more than a letter with an accent, so the folding leaves them. Most keyboards do not have
    /// them. The replacements are those of Unicode's transform "Latin-ASCII".
    private static let plainLetters: [Unicode.Scalar: String] = [
        "æ": "ae", "œ": "oe", "ø": "o", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ħ": "h", "ŧ": "t", "ŋ": "n",
        "ı": "i", "ª": "a", "º": "o",
    ]

    /// Empty for everything that is neither a letter nor a digit.
    private static func plainText(of scalar: Unicode.Scalar) -> String {
        let properties = scalar.properties
        // The digit 2 counts in every script and at every height, as in "m²". A fraction such as "½" is no digit.
        if let digit = properties.numericValue, [.decimal, .digit].contains(properties.numericType) {
            return String(Int(digit))
        }
        return switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .letterNumber, .otherNumber:
            plainLetters[scalar] ?? String(scalar)
        // Also for a modifier letter, which some texts have in place of an apostrophe.
        default: ""
        }
    }

    /// How well a name fits what the person has typed. The best one comes last.
    enum Fit: Comparable { case no, inPart, asAWhole }

    static func fit(of name: String, to text: String) -> Fit {
#if DEBUG
        nameUseObserver?()
#endif
        return name == text ? .asAWhole : text.isEmpty || name.contains(text) ? .inPart : .no
    }

#if DEBUG
    /// Runs each time a name is read, folded or compared. Tests use it to prove that no name is used while secure input
    /// is active.
    @TaskLocal public static var nameUseObserver: (@Sendable () -> Void)?
#endif
}

/// What the person types to find a control by its name.
struct QuickModeNameSearch: Equatable, Sendable {
    /// Letters and digits only, see `QuickModeSearch.lettersAndDigits`.
    private(set) var text = ""
    /// The key that begins a search came twice. Then only a control with exactly this name is chosen, also if it is the
    /// only one that fits. A macro needs that, because nobody looks at what it clicks.
    private(set) var isExact = false

    var isEmpty: Bool { text.isEmpty && !isExact }

    /// The search after one more key. Nil if the key does nothing.
    func pressing(_ key: String, with modifiers: Set<KeyModifier> = []) -> Self? {
        var next = self
        if key == GridKeys.undo {
            guard !isEmpty else { return nil }
            if text.isEmpty { next.isExact = false } else { next.text.removeLast() }
        } else if let typed = QuickModeSearch.text(forKey: key, with: modifiers) {
            next.text += typed
        } else {
            guard key == QuickModeSearch.startKey, isEmpty else { return nil }
            next.isExact = true
        }
        return next
    }

    func withoutText() -> Self { Self(isExact: isExact) }

    // MARK: On the overlay

    private static let longestShownText = 24
    /// The status needs room for this one.
    static let longest = Self(text: String(repeating: "m", count: longestShownText), isExact: true)

    /// Of a long text only the end, because Delete takes letters back from there.
    var shownText: String {
        text.count > Self.longestShownText ? "…" + text.suffix(Self.longestShownText - 1) : text
    }
}

/// Decides whether the names of the controls in one window may be used.
///
/// While secure input is active, for example in a password field, Arpino uses no names. The guard is asked directly
/// before each use of a name, and once more before a result of a search is shown. One refusal is final: these names
/// cannot be used again, whatever macOS says later.
public final class QuickModeNameGuard: @unchecked Sendable, Equatable {
    private let lock = NSLock()
    private var refused = false
    private let permission: @Sendable () -> Bool

    public init(_ permission: @escaping @Sendable () -> Bool) { self.permission = permission }

    /// For controls without names.
    public static let unrestricted = QuickModeNameGuard { true }

    public func permits() -> Bool {
        if hasRefused { return false }
        // This can ask macOS, so it runs outside the lock. Another caller can get a refusal in the meantime. So the
        // answer counts only together with the stored refusal.
        let isPermitted = permission()
        return lock.withLock {
            if !isPermitted { refused = true }
            return !refused
        }
    }

    public var hasRefused: Bool { lock.withLock { refused } }

    public static func == (lhs: QuickModeNameGuard, rhs: QuickModeNameGuard) -> Bool { lhs === rhs }
}
