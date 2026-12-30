import Testing
@testable import ArpinoCore

@Suite("The key map")
struct KeyMapTests {
    private static let grid = ActivationShortcut.press(
        KeyChord(physicalKey: "Space", modifiers: [.shift, .command]))
    private static let quickMode = ActivationShortcut.press(
        KeyChord(physicalKey: "Space", modifiers: [.control, .shift, .command]))
    private static let withTaps = RuntimeSettings.testing.withTaps(grid: .oneCommandTap, quick: .oneOptionTap)

    @Test("Each shortcut opens its own mode")
    func shortcuts() throws {
        let map = KeyMap.testing(settings: try .testing(["shortcuts.freeMode": "control+shift+M"]))
        #expect(map.mode(for: Self.grid) == .grid && map.mode(for: Self.quickMode) == .quick)
        #expect(map.mode(for: .press(KeyChord(physicalKey: "M", modifiers: [.control, .shift]))) == .free)
        #expect(map.mode(for: .press(KeyChord(physicalKey: "Space", modifiers: [.command]))) == nil)
        #expect(map.mode(for: .tap(.oneCommandTap)) == nil)
    }

    @Test("A tap opens its mode instead of a key")
    func taps() {
        let map = KeyMap.testing(settings: Self.withTaps)
        #expect(map.mode(for: .tap(.oneCommandTap)) == .grid && map.mode(for: .tap(.oneOptionTap)) == .quick)
        #expect(map.mode(for: Self.grid) == nil && map.mode(for: Self.quickMode) == nil)
    }

    /// Two quick taps that are meant as two single ones must not get lost.
    @Test("The second of two taps also does what one tap does. One tap never does what two do")
    func doubleTaps() {
        let one = KeyMap.testing(settings: .testing.withTaps(grid: .oneCommandTap))
        #expect(one.mode(for: .tap(.twoCommandTaps)) == .grid)
        let two = KeyMap.testing(settings: .testing.withTaps(grid: .twoCommandTaps))
        #expect(two.mode(for: .tap(.twoCommandTaps)) == .grid && two.mode(for: .tap(.oneCommandTap)) == nil)
    }

    @Test("Without a way to find controls, nothing opens Quick Mode")
    func noQuickMode() {
        #expect(KeyMap.testing(opensQuickMode: false).mode(for: Self.quickMode) == nil)
        let withTaps = KeyMap.testing(settings: Self.withTaps, opensQuickMode: false)
        #expect(withTaps.mode(for: .tap(.oneOptionTap)) == nil && withTaps.mode(for: .tap(.oneCommandTap)) == .grid)
    }

    @Test("A mode without a shortcut in the settings opens with none")
    func noShortcut() throws {
        let map = KeyMap.testing(settings: try .testing(["shortcuts.quickMode": .null]))
        #expect(map.mode(for: Self.quickMode) == nil)
        #expect(ArpinoSettings.defaults.runtime.shortcuts.freeMode == nil)
    }

    @Test("Each mode keeps the keys that have a job there", arguments: [
        (SessionMode.grid, ["Tab", "Delete", "Escape", "ArrowUp", "PageUp", "Return"], ["F1", "Home"]),
        (.quick, ["Tab", "Delete", "Escape", "PageUp", "Return"], ["F1", "Home", "ArrowUp"]),
        (.free, ["Escape", "W", "Return", "U", "G"], ["F1", "Home", "Tab", "Delete", "PageUp", "P", "1", "X"]),
    ])
    func kept(in mode: SessionMode, keys: [String], others: [String]) {
        let map = KeyMap.testing()
        for key in keys { #expect(map.keeps(.down(key, [.command]), in: mode) == (key != "Tab" && key != "ArrowUp")) }
        for key in keys { #expect(map.keeps(.down(key), in: mode), "\(key)") }
        for key in others { #expect(!map.keeps(.down(key), in: mode), "\(key)") }
    }

    /// Only a shortcut goes to the app in front.
    @Test("The grid and Quick Mode keep every key that types a character", arguments: [SessionMode.grid, .quick])
    func typingKeys(in mode: SessionMode) {
        let map = KeyMap.testing()
        for key in KeyNames.typing {
            #expect(map.keeps(.down(key), in: mode) && map.keeps(.down(key, [.shift]), in: mode), "\(key)")
        }
        for modifier in [KeyModifier.control, .option, .command] {
            #expect(!map.keeps(.down("P", [modifier]), in: mode) && map.keeps(.down("A", [modifier]), in: mode))
        }
    }

    @Test("No mode keeps the shortcut for Pause, also if its key has a job there", arguments: [
        SessionMode.grid, .quick, .free,
    ])
    func pause(in mode: SessionMode) throws {
        let map = KeyMap.testing(settings: try .testing(["shortcuts.pause": "control+option+D"]))
        #expect(!map.keeps(.down("D", [.control, .option]), in: mode) && map.keeps(.down("D", [.control]), in: mode))
    }

    @Test("The keys that the person has chosen have a job, and the default ones have none any more")
    func ownKeys() throws {
        let keyMap = KeyMap.testing(settings: try .testing([
            "grid.repeatKey": "F5", "drag.key": "F6", "actions.nextAction": "F7",
        ]))
        for key in ["F5", "F6", "F7", "Tab"] { #expect(keyMap.keeps(.down(key), in: .grid), "\(key)") }
        #expect(!keyMap.keeps(.down("PageUp"), in: .grid))
        // With Command, a letter without a job is a shortcut of the app.
        #expect(!keyMap.keeps(.down("U", [.command]), in: .grid))
        #expect(!KeyMap.testing(settings: .testing.with(\.dragControl, nil)).keeps(.down("U", [.command]), in: .grid))
    }

    @Test("Only the keys of the grid choose")
    func choosingKeys() {
        let map = KeyMap.testing()
        for key in GridKeyMatrix.defaults.keys { #expect(map.isChoosingKey(key), "\(key)") }
        for key in ["Space", "Return", "Z", "C", "M", "P", "1"] { #expect(!map.isChoosingKey(key), "\(key)") }
    }
}
