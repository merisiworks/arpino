import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@MainActor
@Suite("Changing a key in Settings")
struct SettingsKeysTests {
    // MARK: Which key

    struct Swap: Sendable, CustomTestStringConvertible {
        let control: String
        let key: UInt16
        let character: String
        let other: String
        let sentence: String
        var testDescription: String { sentence }
    }

    @Test("A key that has another job changes places with it. This is one step", arguments: [
        Swap(control: "freeMode.keys.up", key: .keyS, character: "s", other: "freeMode.keys.down",
             sentence: "Up and Down have changed places."),
        Swap(control: "actions.click", key: .keyZ, character: "z", other: "actions.doubleClick",
             sentence: "Click and Double-click have changed places."),
        Swap(control: "grid.keys.0", key: .keyS, character: "s", other: "grid.keys.1",
             sentence: "The grid key A and the grid key S have changed places."),
        Swap(control: "actions.doubleClick", key: .keyQ, character: "q", other: "grid.keys.10",
             sentence: "Double-click and the grid key Q have changed places."),
    ])
    func swap(_ swap: Swap) async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        let old = [try person.control(swap.control).textValue, try person.control(swap.other).textValue]
        try person.use(swap.control)
        #expect(person.shows("Press a key. Escape keeps the old one."))
        try person.press(swap.key, swap.character)
        #expect(try person.control(swap.control).textValue == old[1])
        #expect(try person.control(swap.other).textValue == old[0])
        #expect(person.shows(swap.sentence) && person.announcements.last == swap.sentence)
        person.choose(.undo)
        #expect(person.settings == .defaults && person.title(of: .undo) == nil)
        #expect(try person.control(swap.control).textValue == old[0])
    }

    /// What another program does to the file while the recorder for a key listens, and the key that comes then.
    struct NewerKey: Sendable, CustomTestStringConvertible {
        let recorder: String
        let file: String
        let key: UInt16
        let character: String
        let testDescription: String
    }

    @Test("If another program has changed one of two keys in the meantime, they do not change places", arguments: [
        NewerKey(recorder: "actions.click", file: #"{ "actions": { "click": "P" } }"#, key: .keyZ, character: "z",
                 testDescription: "The recorder's own key"),
        // Z was the key for a double click. Now this would become the space.
        NewerKey(recorder: "actions.click", file: #"{ "actions": { "doubleClick": "O" } }"#, key: .keyO,
                 character: "o", testDescription: "A key that was free"),
        NewerKey(recorder: "actions.doubleClick",
                 file: #"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T O"] } }"#, key: .keyO,
                 character: "o", testDescription: "A grid key"),
    ])
    func swapWithANewerKey(_ newer: NewerKey) async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use(newer.recorder)
        try person.folder.write(newer.file)
        #expect(await eventually { person.settings != .defaults })
        try person.press(newer.key, newer.character)
        #expect(await person.waitForTheFile()?.sentence.hasSuffix("This setting has another value now.") == true)
        #expect(person.folder.text() == newer.file && person.editor.undoName == nil)
        #expect(try person.settings == SettingsDocument(newer.file).settings)
        #expect(!person.elements.contains { $0.textValue?.contains("have changed places") == true })
    }

    @Test("If the key has become free in the meantime, only this one setting changes")
    func keyThatIsFreeNow() async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use("actions.click")
        try person.folder.write(#"{ "actions": { "doubleClick": "O" }, "nudge": { "step": 5 } }"#)
        #expect(await eventually { person.settings != .defaults })
        try person.press(.keyZ, "z")
        #expect(await person.waitForTheFile() == nil)
        let keys = person.settings.runtime.actionKeys
        #expect(keys[.click] == "Z" && keys[.doubleClick] == "O" && person.settings.runtime.nudge.step == 5)
    }

    @Test("A free key takes the place of the old one, and nothing else changes")
    func freeKey() async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use("grid.keys.0")
        try person.press(.key1, "1")
        #expect(person.settings.runtime.gridKeys.rows[0] == ["1", "S", "D", "F"])
        #expect(person.title(of: .undo) == "Undo Change Grid Keys")
        try person.use("shortcuts.freeMode")
        try person.press(.keyO, "o", [.control, .command])
        #expect(person.settings.runtime.shortcuts.freeMode?.label == "⌃⌘O")
        #expect(try person.control("shortcuts.freeMode.menu").textValue == "⌃⌘O")
        try person.use("shortcuts.pause")
        try person.press(.keyF13, "\u{F710}")
        #expect(person.settings.runtime.pauseShortcut.label == "F13" && person.shows("F13"))
        await person.waitForTheFile()
        #expect(person.folder.text()?.contains(#""freeMode": "control+command+O""#) == true)
    }

    @Test("A new grid key changes only its own letters in the file, also if it changes places with another one")
    func layoutOfTheGridKeys() async throws {
        let file = #"{ "grid": { "keys": [" A  S D F", "  G   H J  K  ", "L Semicolon Q W", "E R T   Y"] } }"#
        let person = try await SettingsPerson(file, showing: .shortcuts)
        try person.use("grid.keys.0")
        try person.press(.key1, "1")
        try person.use("grid.keys.7")
        try person.press(.keyQ, "q")
        await person.waitForTheFile()
        #expect(person.folder.text() == file.replacing(" A ", with: " 1 ").replacing(" Q ", with: " K ")
            .replacing("J  K ", with: "J  Q "))
    }

    @Test("A drag key that is off comes back with the key that the person records, and with its usual gesture")
    func dragKey() async throws {
        let person = try await SettingsPerson("{ \"drag\": null }", showing: .shortcuts)
        #expect(try person.control("drag.key").textValue == "Off")
        try person.use("drag.key")
        try person.press(.keyO, "o")
        #expect(person.settings.runtime.dragControl == DragControl(key: "O", gesture: .toggle))
        #expect(try person.control("drag.gesture").textValue == "Tap to pick up, tap to drop")
        person.choose(.undo)
        await person.waitForTheFile()
        #expect(person.folder.text() == "{ \"drag\": null }")
    }

    struct Refusal: Sendable, CustomTestStringConvertible {
        let control: String
        let key: UInt16
        let character: String
        var modifiers: NSEvent.ModifierFlags = []
        let sentence: String
        var testDescription: String { "\(control): \(sentence)" }
    }

    @Test("A key that is not possible changes nothing, and the window says why and what to do", arguments: [
        // Space cannot be a grid key, so these two cannot change places.
        Refusal(control: "actions.click", key: .keyA, character: "a",
                sentence: "A is already a grid key. Choose another one."),
        Refusal(control: "actions.click", key: .keyB, character: "b",
                sentence: "B already starts and stops Continuous Grid. Choose another one."),
        Refusal(control: "grid.keys.0", key: .keyF8, character: "\u{F70B}",
                sentence: "Must be a letter, a digit or a punctuation key. Choose another one."),
        // The keypad has its own keys.
        Refusal(control: "actions.click", key: .keyKeypadEnter, character: "\u{3}",
                sentence: "Arpino can't use this key. Choose another one."),
        Refusal(control: "shortcuts.grid", key: .keyKeypadEnter, character: "\u{3}", modifiers: [.control, .option],
                sentence: "Arpino can't use this key. Choose another one."),
        Refusal(control: "actions.click", key: .keyO, character: "o", modifiers: .command,
                sentence: "Press one key without modifiers."),
        Refusal(control: "actions.click", key: .keyHome, character: "\u{F729}",
                sentence: "Arpino can't use this key. Choose another one."),
        Refusal(control: "grid.keys.0", key: .keyHome, character: "\u{F729}",
                sentence: "Arpino can't use this key. Choose another one."),
        // A tap cannot pause Arpino.
        Refusal(control: "shortcuts.grid", key: .keyP, character: "p", modifiers: [.control, .option, .command],
                sentence: "This shortcut is already used by “Pause and resume”. Choose another one."),
        Refusal(control: "shortcuts.quickMode", key: .keyO, character: "o",
                sentence: "Use at least two modifiers, and one of them must be control or command. "
                    + "Only F13 to F20 work without modifiers. Choose another one."),
    ])
    func refusal(_ refusal: Refusal) async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use(refusal.control)
        try person.press(refusal.key, refusal.character, refusal.modifiers)
        #expect(person.settings == .defaults && person.title(of: .undo) == nil)
        #expect(person.shows(refusal.sentence) && person.announcements.last == refusal.sentence)
    }

    @Test("A tap of another mode changes places with it. Two taps of the same key are not the same, so they do not")
    func taps() async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        let old = person.settings.runtime.shortcuts
        let slot = KeySlot.setting("shortcuts.grid")
        person.editor.give("tap rightOption", to: slot)
        #expect(person.settings.runtime.shortcuts.grid == old.quickMode)
        #expect(person.settings.runtime.shortcuts.quickMode == old.grid)
        #expect(person.shows("Grid and Quick Mode have changed places."))
        person.choose(.undo)
        person.editor.give("doubleTap rightOption", to: slot)
        #expect(person.settings == .defaults)
        #expect(person.shows("Right Option is already used by “Quick Mode”. Choose another one."))
    }

    // MARK: Recording

    enum WayOut: CaseIterable {
        case key, keyWithCommand, escape, unknownKey, click, otherControl, otherField, otherPane, otherApp, undo,
             closing, quitting
    }

    @Test("A recorder takes one key press for itself. However it ends, the app gets its keys back",
          arguments: WayOut.allCases)
    func recording(_ way: WayOut) async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use("Click")
        #expect(person.recordings == [true])
        // The key that has started the recorder is still down.
        #expect(try person.hold(.keySpace, " ") && person.recordings == [true])
        switch way {
        case .key:
            try person.press(.keyO, "o")
            #expect(try person.hold(.keyO, "o"), "Without this, macOS would beep, or press the button again")
        case .keyWithCommand: try person.press(.keyW, "w", .command)
        case .escape: try person.press(.keyEscape, "\u{1b}")
        case .unknownKey: try person.press(.keyHome, "\u{F729}")
        case .click: try person.clickElsewhere()
        case .otherControl: person.editor.change(["drag": .null], in: try #require(SettingsRow.at("drag")))
        case .otherField: person.window.makeFirstResponder(person.window.contentView)
        case .otherPane: person.editor.pane = .behavior
        case .otherApp: person.leaveWindow()
        case .undo: person.editor.undo()
        case .closing: person.window.close()
        case .quitting: person.controller.finish()
        }
        #expect(person.recordings == [true, false] && person.editor.recording == nil)
        #expect(person.settings.runtime.actionKeys[.click] == (way == .key ? "O" : "Space"))
        #expect((person.controller.window == nil) == (way == .closing), "Neither ⌘W nor Escape has closed the window")
    }

    @Test("A recorder says what it takes. It takes no taps, and for those there is the menu", arguments: [
        ("Click", "Press a key. Escape keeps the old one."),
        ("Record a shortcut for Pause and resume",
         "Press a key with modifiers, or F13 to F20. Escape keeps the old one."),
        ("Record a shortcut for Quick Mode",
         "Press a key with modifiers, or F13 to F20. Escape keeps the old one. For a tap, use the menu on the left."),
    ])
    func advice(control: String, sentence: String) async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use(control)
        #expect(person.shows(sentence) && person.announcements.last == sentence)
    }

    @Test("A second recorder takes the place of the first, and the app hears of both")
    func secondRecorder() async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use("Click")
        try person.use("Double-click")
        #expect(person.recordings == [true, false, true] && person.editor.recording == .setting("actions.doubleClick"))
        try person.press(.keyO, "o")
        #expect(person.settings.runtime.actionKeys[.click] == "Space")
        #expect(person.settings.runtime.actionKeys[.doubleClick] == "O" && person.recordings.last == false)
    }

    @Test("A recorder ends when the file cannot be changed any more. When it can again, nothing listens",
          arguments: [true, false])
    func recorderAndFile(isReadOnly: Bool) async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        try person.use("Click")
        #expect(person.recordings == [true])
        if isReadOnly {
            #expect(chmod(person.folder.path, 0o400) == 0)
            await withCheckedContinuation { read in person.store.reload { read.resume() } }
        } else {
            try person.folder.write("{ half")
            #expect(await eventually { person.store.problem != nil })
        }
        person.layOut()
        #expect(person.recordings == [true, false] && person.editor.recording == nil)

        #expect(chmod(person.folder.path, 0o600) == 0)
        try person.folder.write("{ }")
        #expect(await eventually { person.store.canChange })
        person.layOut()
        try person.press(.keyO, "o")
        #expect(person.recordings == [true, false] && person.settings == .defaults)
    }

    @Test("If another app has the Pause keys, their row says so")
    func pauseKeysOfAnotherApp() async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        #expect(!person.shows(SettingsRowView.pauseKeysAreTaken))
        person.controller.showPauseKeys(areTaken: true)
        #expect(person.elements.count { $0.textValue == SettingsRowView.pauseKeysAreTaken } == 1)
        person.controller.showPauseKeys(areTaken: false)
        #expect(!person.shows(SettingsRowView.pauseKeysAreTaken))
    }

    // MARK: Defaults

    @Test("Restore Defaults is one step. A setting of another group that has one of these keys gets its default too")
    func restoreDefaults() async throws {
        let text = """
            {
              "actions": { "doubleClick": "O", "click": "P" },
              "grid": { "keys": ["Z S D F", "G H J K", "L Semicolon Q W", "E R T Y"] },
              "nudge": { "step": 3 }
            }
            """
        let person = try await SettingsPerson(text, showing: .shortcuts)
        try person.use("Restore Defaults: Action keys")
        #expect(person.settings.runtime.actionKeys == .defaults && person.settings.runtime.gridKeys == .defaults)
        #expect(person.settings.runtime.nudge.step == 3)
        #expect(person.shows("These have their defaults too, because they had one of these keys: Grid keys."))
        #expect(try person.control("Restore Defaults: Action keys").isEnabled == false)
        #expect(person.title(of: .undo) == "Undo Restore Defaults")
        person.choose(.undo)
        await person.waitForTheFile()
        #expect(person.folder.text() == text)
    }
}
