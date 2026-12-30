/// The keys that one place in the settings file accepts. A name is a position on a US keyboard, whatever the layout in
/// use prints there.
struct KeyNames: Sendable {
    enum Mode: Sendable {
        case grid
        case freeMode
    }

    /// The name of this list in the JSON Schema.
    let id: String
    let names: [String]
    /// The modes in which these keys have their job. In one mode, a key has one job. For shortcuts this is empty: they
    /// work everywhere, and `SettingsCheck` compares them with the other keys.
    let modes: Set<Mode>
    /// The same in words, for the sentence about another value.
    let accepted: String

    private init(
        _ id: String, in modes: Set<Mode>, accepted: String = "a key name, such as \"O\", \"Quote\" or \"F13\"",
        where accepts: (String) -> Bool
    ) {
        self.id = id
        self.modes = modes
        self.accepted = accepted
        names = Self.all.filter(accepts)
    }

    static let letters = words("A B C D E F G H I J K L M N O P Q R S T U V W X Y Z")
    static let digits = words("0 1 2 3 4 5 6 7 8 9")
    static let punctuation = words(
        "Semicolon Quote Comma Period Slash Backslash LeftBracket RightBracket Minus Equal Grave")
    /// Only wide keyboards have these keys, so hardly any app uses them, and firmware can send them from any key. They
    /// can open a mode without a modifier.
    static let freeFunctionKeys = words("F13 F14 F15 F16 F17 F18 F19 F20")

    /// Keys that type, but that only some keyboards have: the extra keys of European and Japanese ones, and the keypad.
    /// They have no job, and no setting accepts them.
    static let extraTypingKeys = KeyLegend.extraKeys + words("KeypadDecimal KeypadComma KeypadPlus KeypadMinus "
        + "KeypadMultiply KeypadDivide KeypadEquals KeypadEnter "
        + "Keypad0 Keypad1 Keypad2 Keypad3 Keypad4 Keypad5 Keypad6 Keypad7 Keypad8 Keypad9")
    /// Every key that types a character, whatever the layout in use prints there.
    static let typing = Set(letters + digits + punctuation + words("Space Return Tab") + extraTypingKeys)

    /// The keys of macOS in the top row of a keyboard from Apple. The ones for the volume and the light of the screen
    /// are no keys to macOS, so Arpino never sees them.
    static let ofMacOS = Set(words("MissionControl Launchpad Spotlight Dictation Focus"))
    /// The ones after which the person types or speaks elsewhere. Launchpad is the Apps view now.
    static let toOtherText = Set(words("Launchpad Spotlight Dictation"))
    /// With Shift and Command, these take a picture of the screen, of a part of it, or of the Touch Bar.
    static let ofPictures = Set(words("3 4 5 6"))

    /// Every key name that a setting can have.
    static let all = letters + digits + words("F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12") + freeFunctionKeys
        + words("Space Return Tab Delete PageUp PageDown ArrowUp ArrowDown ArrowLeft ArrowRight") + punctuation

    /// The jobs that no setting can change, as the end of a sentence.
    static let fixedJobs = [
        "Escape": "closes the open mode",
        "Delete": "goes back one step",
        "Tab": "goes to the next suggested control",
        "LeftBracket": "goes to the previous display",
        "RightBracket": "goes to the next display",
        "ArrowUp": "nudges the target",
        "ArrowDown": "nudges the target",
        "ArrowLeft": "nudges the target",
        "ArrowRight": "nudges the target",
        "B": "starts and stops Continuous Grid",
        "C": "finds a control near the selection",
        "G": "goes back to the grid",
        "M": "goes to Free Mode",
        "Slash": "starts a search in Quick Mode",
    ]

    /// `grid.keys`. A key here must print a character, for the labels. G and Slash can also choose, because their other
    /// jobs are in Free Mode and in the search of Quick Mode.
    static let grid = Self(
        "gridKey", in: [.grid],
        accepted: "a letter, a digit or a punctuation key, such as \"O\" or \"Quote\""
    ) {
        (letters + digits + punctuation).contains($0) && (fixedJobs[$0] == nil || ["G", "Slash"].contains($0))
    }

    /// `actions`.
    static let action = Self("actionKey", in: [.grid]) { fixedJobs[$0] == nil }

    /// The confirm key and the drag key. They work in Free Mode too.
    static let actionInBothModes = Self("actionKey", in: [.grid, .freeMode]) { fixedJobs[$0] == nil }

    /// `grid.repeatKey`. Tab can repeat a click, because Continuous Grid suggests no control at the same time.
    static let repeatAction = Self("repeatKey", in: [.grid]) { fixedJobs[$0] == nil || $0 == "Tab" }

    /// The keys of Free Mode that move, set the speed and press a button.
    static let freeMode = Self("freeModeKey", in: [.freeMode]) { !["G", "M"].contains($0) }

    /// The keys of Free Mode that scroll. They may use M, because M opens Free Mode only from the other modes.
    static let freeModeScroll = Self("scrollKey", in: [.freeMode]) { $0 != "G" }

    /// Throws what is wrong with a name in this place.
    func check(_ name: String) throws(SettingsRefusal) {
        if names.contains(name) { return }
        if let job = Self.fixedJobs[name] { throw SettingsRefusal(message: "\"\(name)\" already \(job).") }
        throw SettingsRefusal(message: SettingsRule.key(self).sentence)
    }

    private static func words(_ text: String) -> [String] {
        text.split(separator: " ").map(String.init)
    }
}
