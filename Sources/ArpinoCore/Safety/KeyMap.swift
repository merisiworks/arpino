/// What every key means to the kernel, made from the settings. The runtime gives the kernel a new one whenever that
/// changes.
public struct KeyMap: Equatable, Sendable {
    /// The number of the settings. The kernel refuses what was begun with other ones.
    let generation: UInt64
    let settings: RuntimeSettings
    /// Quick Mode opens only where Arpino can find the front window and its controls.
    let opensQuickMode: Bool

    // The keys that have a job in an open mode.
    private let gridKeys: Set<String>
    private let quickModeKeys: Set<String>
    private let freeModeKeys: Set<String>

    init(generation: UInt64, settings: RuntimeSettings, opensQuickMode: Bool) {
        self.generation = generation
        self.settings = settings
        self.opensQuickMode = opensQuickMode

        let drag = settings.dragControl.map { [$0.key] } ?? []
        // Letters choose, actions click and M opens Free Mode in the same way in the grid and in Quick Mode.
        let inBoth = settings.actionKeys.all.union(settings.gridKeys.keys)
            .union([GridKeys.cancel, GridKeys.undo, GridKeys.next, GridKeys.continuousGrid, GridKeys.freeMode])
        gridKeys = inBoth.union(drag).union(GridKeys.displays.keys).union(GridKeys.arrows.keys)
            .union([GridKeys.findControl, settings.repeatKey])
        quickModeKeys = inBoth.union([QuickModeSearch.startKey])
        freeModeKeys = settings.freeMode.keys.all.union(drag).union(GridKeys.arrows.keys)
            .union([GridKeys.cancel, GridKeys.backToGrid, settings.actionKeys[.confirm]])
    }

    /// What this shortcut opens, whether a mode is open or not. On a layout where it locks the Mac, it opens nothing.
    func mode(for shortcut: ActivationShortcut) -> SessionMode? {
        if shortcut.locksTheScreen { return nil }
        let mode = settings.shortcuts.mode(for: shortcut)
        return mode == .quick && !opensQuickMode ? nil : mode
    }

    /// The keys that no open mode takes, also not while the drag key holds an item: those of macOS, the arrow keys with
    /// a modifier, and the shortcut for Pause. The keyboard listener takes that one itself. It asks here only while the
    /// shortcut belongs to the open Arpino menu, or to a window that records keys.
    func passesInEveryMode(_ event: KeyEvent) -> Bool {
        event.isForMacOS || event.isArrowShortcut || event.chord == settings.pauseShortcut
    }

    /// Whether the open mode keeps this press from the app in front.
    ///
    /// It keeps every key that has a job there, whatever modifiers are held. The grid and Quick Mode also keep every
    /// other key that types a character, so a wrong key types nothing into the app. With Control, Option or Command,
    /// such a key is a shortcut of the app.
    ///
    /// - Parameter lettersNudge: Whether W, A, S and D move the target now. They need not be grid keys.
    func keeps(_ event: KeyEvent, in mode: SessionMode, lettersNudge: Bool = false) -> Bool {
        guard !passesInEveryMode(event) else { return false }
        let key = event.physicalKey
        let types = event.modifiers.isSubset(of: [.shift]) && KeyNames.typing.contains(key)
        return switch mode {
        case .grid: types || gridKeys.contains(key) || lettersNudge && GridKeys.letterNudges[key] != nil
        case .quick: types || quickModeKeys.contains(key) || key == settings.actionKeys.confirmInSearch
        case .free: freeModeKeys.contains(key)
        }
    }

    /// Whether this key chooses a row, a column or a point, or is a letter of a label in Quick Mode.
    func isChoosingKey(_ key: String) -> Bool { settings.gridKeys.index(of: key) != nil }

    /// The same about a press. With some modifiers, such a key can open a mode or belong to macOS.
    func chooses(_ event: KeyEvent) -> Bool {
        isChoosingKey(event.physicalKey) && mode(for: .press(event.chord)) == nil && !passesInEveryMode(event)
    }

    /// Whether this key begins a search by name in Quick Mode. As a letter of a label it cannot.
    func beginsSearch(_ key: String) -> Bool { key == QuickModeSearch.startKey && !isChoosingKey(key) }
}
