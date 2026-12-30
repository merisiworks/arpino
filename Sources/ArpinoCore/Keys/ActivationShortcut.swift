/// What a person presses to open a mode.
public enum ActivationShortcut: Hashable, Sendable {
    /// A key, usually together with modifiers.
    case press(KeyChord)
    /// One or two taps on a modifier key.
    case tap(ModifierActivationGesture)

    public var chord: KeyChord? {
        guard case .press(let chord) = self else { return nil }
        return chord
    }

    public var tap: ModifierActivationGesture? {
        guard case .tap(let gesture) = self else { return nil }
        return gesture
    }

    /// For a list: "⇧⌘Space" or "Double-tap Right Command (⌘)".
    public var label: String {
        switch self {
        case .press(let chord): chord.label
        case .tap(let gesture): gesture.label
        }
    }

    /// Whether these keys lock the Mac with the keyboard layout in use. Then they open nothing.
    public var locksTheScreen: Bool { chord?.locksTheScreen == true }

    /// For a sentence that tells someone what to do: "Press ⇧⌘Space" or "Tap Right Command twice". Nil if that would
    /// lock the Mac.
    public var instruction: String? {
        switch self {
        case .press(let chord): locksTheScreen ? nil : "Press \(chord.label)"
        case .tap(let gesture): gesture.instruction
        }
    }

    /// Whether the same keys can mean both. One tap of a modifier is also the beginning of two taps.
    func conflicts(with other: ActivationShortcut) -> Bool {
        switch (self, other) {
        case (.press(let chord), .press(let other)): chord == other
        case (.tap(let gesture), .tap(let other)): gesture.modifier == other.modifier
        case (.press, .tap), (.tap, .press): false
        }
    }
}

/// The shortcuts that open a mode.
public struct ActivationShortcuts: Equatable, Sendable {
    public var grid: ActivationShortcut
    /// Nil if no shortcut opens Quick Mode.
    public var quickMode: ActivationShortcut?
    /// Nil if only the grid opens Free Mode.
    public var freeMode: ActivationShortcut?

    public init(grid: ActivationShortcut, quickMode: ActivationShortcut?, freeMode: ActivationShortcut? = nil) {
        self.grid = grid
        self.quickMode = quickMode
        self.freeMode = freeMode
    }

    /// What this shortcut opens. The second of two taps is a tap too, so it also does what one tap does.
    public func mode(for shortcut: ActivationShortcut) -> SessionMode? {
        switch shortcut {
        case grid: .grid
        case quickMode: .quick
        case freeMode: .free
        case .tap(let gesture) where gesture.tap == .doubleTap:
            mode(for: .tap(ModifierActivationGesture(modifier: gesture.modifier, tap: .singleTap)))
        case .press, .tap: nil
        }
    }
}

// MARK: - Key shortcuts

extension KeyChord {
    /// As macOS writes it in a menu: "⇧⌘Space".
    public var label: String {
        let symbols: KeyValuePairs<KeyModifier, String> = [.control: "⌃", .option: "⌥", .shift: "⇧", .command: "⌘"]
        let key = switch physicalKey {
        case "ArrowUp": "↑"
        case "ArrowDown": "↓"
        case "ArrowLeft": "←"
        case "ArrowRight": "→"
        default: KeyLegends.name(of: physicalKey)
        }
        return symbols.filter { modifiers.contains($0.key) }.map(\.value).joined() + key
    }

    /// Whether macOS has this shortcut for itself, so that it never opens a mode.
    private var belongsToMacOS: Bool {
        // Many keyboards have a key for all four modifiers. With them, macOS has only the shortcut that collects a
        // diagnosis.
        if modifiers.count == 4 { return physicalKey == "Period" }
        return switch physicalKey {
        // Lock the screen and log out.
        case "Q": modifiers.isSuperset(of: [.control, .command]) || modifiers.isSuperset(of: [.shift, .command])
        case let key where KeyNames.ofPictures.contains(key): modifiers.isSuperset(of: [.shift, .command])
        // Emoji, and a search in Finder.
        case "Space": modifiers == [.control, .command] || modifiers == [.option, .command]
        // Go through the open apps.
        case "Tab": modifiers == [.shift, .command]
        default: false
        }
    }
}

// MARK: - The settings file

extension ActivationShortcut {
    /// As the settings file has it: `tap rightCommand`, `control+option+G` or `F13`.
    public var text: String {
        switch self {
        case .press(let chord): chord.text
        case .tap(let gesture): "\(gesture.tap == .singleTap ? "tap" : "doubleTap") \(gesture.modifier.rawValue)"
        }
    }

    /// Throws what is wrong with the text. Not every shortcut can be a tap.
    init(text: String, orTap: Bool = true) throws(SettingsRefusal) {
        let sentence = SettingsRule.shortcut(orTap: orTap).sentence
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        guard words.count == 2, let tap: ActivationGestureTap = ["tap": .singleTap, "doubleTap": .doubleTap][words[0]]
        else {
            self = .press(try KeyChord(text: text, orElse: sentence))
            return
        }
        guard orTap else { throw SettingsRefusal(message: sentence) }
        guard let modifier = ActivationGestureModifier(rawValue: String(words[1])) else {
            let names = ActivationGestureModifier.allCases.map(\.rawValue).joined(separator: ", ")
            throw SettingsRefusal(message: "Only these keys can be tapped: \(names).")
        }
        self = .tap(ModifierActivationGesture(modifier: modifier, tap: tap))
    }
}

extension KeyChord {
    public var text: String {
        (KeyModifier.allCases.filter(modifiers.contains).map(\.rawValue) + [physicalKey]).joined(separator: "+")
    }

    /// `sentence` is about a text that is no shortcut at all.
    fileprivate init(text: String, orElse sentence: String) throws(SettingsRefusal) {
        var names = text.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        let key = names.removeLast()
        guard KeyNames.all.contains(key) else {
            throw SettingsRefusal(message: sentence)
        }
        let modifiers = names.compactMap(KeyModifier.init)
        guard modifiers.count == names.count, Set(modifiers).count == names.count else {
            throw SettingsRefusal(message: "The modifiers are control, option, shift and command, each at most once.")
        }
        self.init(physicalKey: key, modifiers: Set(modifiers))
        if KeyNames.freeFunctionKeys.contains(key) { return }
        guard modifiers.count >= 2, modifiers.contains(.control) || modifiers.contains(.command) else {
            throw SettingsRefusal(message: "Use at least two modifiers, and one of them must be control or command. "
                + "Only F13 to F20 work without modifiers.")
        }
        if belongsToMacOS { throw SettingsRefusal(message: "macOS uses this shortcut.") }
    }
}
