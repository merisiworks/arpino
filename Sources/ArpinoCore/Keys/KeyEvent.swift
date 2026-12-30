// Keys as Arpino sees them. A key has the name of its place on a US keyboard, whatever it types on the keyboard in use.

/// The modifiers that count, in the order in which macOS writes them. Fn and Caps Lock change nothing.
public enum KeyModifier: String, CaseIterable, Sendable {
    case control
    case option
    case shift
    case command
}

/// A key together with modifiers.
public struct KeyChord: Hashable, Sendable {
    public let physicalKey: String
    public let modifiers: Set<KeyModifier>

    public init(physicalKey: String, modifiers: Set<KeyModifier>) {
        self.physicalKey = physicalKey
        self.modifiers = modifiers
    }

    /// Control-Command-Q. A person who presses it may go away without a look at the screen. Some layouts have the Q in
    /// another place, some only while Command is held, and some have none. So the place of the US keyboard counts too.
    /// What a key types decides, because its name on the screen can be another one, see `KeyLegend.make`.
    ///
    /// Arpino never takes these keys, also not if they are a shortcut in the settings. That can be so after a change of
    /// the layout.
    public var locksTheScreen: Bool {
        modifiers == [.control, .command]
            && (physicalKey == "Q" || KeyLegends.current.searchText(forKey: physicalKey) == "q")
    }
}

public enum KeyPhase: Equatable, Sendable {
    case down
    case up
}

/// A key went down or up.
public struct KeyEvent: Equatable, Sendable {
    public let physicalKey: String
    public let phase: KeyPhase
    public let modifiers: Set<KeyModifier>
    /// macOS sends more of these while a key stays down.
    public let isRepeat: Bool
    /// Whether the keyboard shows this key as down at its press. Then a read of the keyboard can also find its release.
    /// False for a key that another program has sent, or has made from another key.
    public let canBeRead: Bool
    /// The person holds a mouse button. Then no shortcut opens a mode, and no click or drag gets in the way of theirs.
    public let isBesideMouseButton: Bool

    public init(physicalKey: String, phase: KeyPhase, modifiers: Set<KeyModifier> = [], isRepeat: Bool = false,
                canBeRead: Bool = true, isBesideMouseButton: Bool = false) {
        self.physicalKey = physicalKey
        self.phase = phase
        self.modifiers = modifiers
        self.isRepeat = isRepeat
        self.canBeRead = canBeRead
        self.isBesideMouseButton = isBesideMouseButton
    }
}

extension KeyEvent {
    public var isFreshPress: Bool { phase == .down && !isRepeat }

    /// The key together with the modifiers that are held.
    public var chord: KeyChord { KeyChord(physicalKey: physicalKey, modifiers: modifiers) }

    /// Command-Tab, also with Shift. Arpino sees it before macOS shows its app switcher.
    var opensAppSwitcher: Bool {
        physicalKey == GridKeys.next && (modifiers == [.command] || modifiers == [.command, .shift])
    }

    /// The person goes on in another app, in Spotlight or in the Apps view, or they speak. So the open mode is over.
    var leavesTheMode: Bool { opensAppSwitcher || KeyNames.toOtherText.contains(physicalKey) }

    /// macOS keeps these for itself, so no app moves its page: its own keys in the top row, Command-Tab, the shortcut
    /// that locks the screen, and those that take a picture of it. For the picture with Shift-Command-3, what Arpino
    /// shows must stay.
    public var isForMacOS: Bool {
        opensAppSwitcher || chord.locksTheScreen || KeyNames.ofMacOS.contains(physicalKey)
            || KeyNames.ofPictures.contains(physicalKey) && modifiers.subtracting([.control]) == [.command, .shift]
    }

    /// An arrow key with Control, Option or Command. It goes to another desktop, or moves the text cursor of the app in
    /// front.
    var isArrowShortcut: Bool { GridKeys.arrows[physicalKey] != nil && !modifiers.isSubset(of: [.shift]) }
}
