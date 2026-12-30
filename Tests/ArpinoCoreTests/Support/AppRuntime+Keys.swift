@testable import ArpinoCore

extension KeyEvent {
    /// The key goes down, while these modifiers are held.
    static func down(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyEvent {
        KeyEvent(physicalKey: key, phase: .down, modifiers: modifiers)
    }

    static func up(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyEvent {
        KeyEvent(physicalKey: key, phase: .up, modifiers: modifiers)
    }

    /// macOS sends the press of a held key again and again.
    static func repeated(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyEvent {
        KeyEvent(physicalKey: key, phase: .down, modifiers: modifiers, isRepeat: true)
    }

    /// ⇧⌘Space opens the grid in the settings for tests.
    static let shortcutDown = KeyEvent.down("Space", [.shift, .command])
    static let shortcutUp = KeyEvent.up("Space")
}

/// What a person does, for tests that work without a `RuntimeStage`.
extension AppRuntime {
    /// A key goes down, or up.
    @discardableResult
    func press(_ key: String, _ phase: KeyPhase = .down, modifiers: Set<KeyModifier> = []) -> KeyRouting {
        handleKey(KeyEvent(physicalKey: key, phase: phase, modifiers: modifiers))
    }

    func tap(_ keys: String...) {
        for key in keys { press(key); press(key, .up) }
    }

    /// Opens the grid with its shortcut, and from there Free Mode.
    func openFreeMode() {
        _ = handleKey(.shortcutDown)
        _ = handleKey(.shortcutUp)
        tap("M")
    }
}
