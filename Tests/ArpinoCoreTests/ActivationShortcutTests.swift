import Testing
@testable import ArpinoCore

/// What a person can press to open a mode, or to pause Arpino.
@Suite("Shortcuts")
struct ActivationShortcutTests {
    private func accepts(_ text: String) -> Bool { (try? ActivationShortcut(text: text)) != nil }

    /// Why Arpino refuses this text.
    private func refusal(_ text: String) -> String? {
        do throws(SettingsRefusal) {
            _ = try ActivationShortcut(text: text)
            return nil
        } catch {
            return error.message
        }
    }

    // MARK: Key shortcuts

    @Test("A key shortcut needs two modifiers, and one of them is Command or Control")
    func modifiers() {
        let accepted: [Set<KeyModifier>] = [
            [.shift, .command], [.option, .command], [.control, .command], [.control, .shift], [.control, .option],
            [.control, .option, .shift], [.control, .option, .command], [.control, .shift, .command],
            [.option, .shift, .command], [.control, .option, .shift, .command],
        ]
        for modifiers in Set<KeyModifier>.all {
            let chord = KeyChord(physicalKey: "K", modifiers: modifiers)
            #expect(accepts(chord.text) == accepted.contains(modifiers), "\(chord.label)")
        }
    }

    @Test("F13 to F20 open a mode alone, and with any modifiers. The other function keys need two")
    func functionKeys() {
        for number in 1...20 {
            for modifiers in Set<KeyModifier>.all {
                let text = KeyChord(physicalKey: "F\(number)", modifiers: modifiers).text
                let withLetter = KeyChord(physicalKey: "K", modifiers: modifiers).text
                #expect(accepts(text) == (number >= 13 || accepts(withLetter)),
                        "\(text)")
            }
        }
    }

    @Test("Every key that Arpino knows can be part of a shortcut")
    func keys() {
        for key in KeyNames.all { #expect(accepts("control+option+\(key)"), "\(key)") }
        for key in ["Escape", "KeypadEnter", "k", ""] { #expect(!accepts("control+option+\(key)"), "\(key)") }
    }

    @Test("Fn is no part of a shortcut")
    func fn() { #expect(!accepts("control+function+F8")) }

    /// The one with all four modifiers is in `man sysdiagnose`.
    @Test("Arpino refuses what macOS uses for itself, and Meh and Hyper work with every other key")
    func shortcutsOfMacOS() {
        let ofMacOS = [
            "⌃⌥⇧⌘.", "⌃⌘Space", "⌥⌘Space", "⇧⌘Tab",
            "⇧⌘Q", "⌥⇧⌘Q", "⌃⌘Q", "⌃⇧⌘Q", "⌃⌥⌘Q",
            "⇧⌘3", "⌃⇧⌘3", "⌥⇧⌘3", "⇧⌘4", "⌃⇧⌘4", "⌥⇧⌘4", "⇧⌘5", "⌃⇧⌘5", "⌥⇧⌘5", "⇧⌘6", "⌃⇧⌘6", "⌥⇧⌘6",
        ]
        let all = KeyNames.all.flatMap { key in Set<KeyModifier>.all.map { KeyChord(physicalKey: key, modifiers: $0) } }
        let found = all.filter { refusal($0.text) == "macOS uses this shortcut." }.map(\.label)
        #expect(Set(found) == Set(ofMacOS) && found.count == ofMacOS.count)
    }

    // MARK: The settings file

    @Test("The file has a shortcut as text, and the order of its modifiers does not matter", arguments: [
        ("tap rightCommand", .tap(.oneCommandTap)),
        ("doubleTap rightOption", .tap(.twoOptionTaps)),
        ("tap rightControl", .tap(.init(modifier: .rightControl, tap: .singleTap))),
        ("doubleTap rightShift", .tap(.init(modifier: .rightShift, tap: .doubleTap))),
        ("control+option+shift+command+G",
         .press(.init(physicalKey: "G", modifiers: [.control, .option, .shift, .command]))),
        ("shift+F13", .press(.init(physicalKey: "F13", modifiers: [.shift]))),
        ("F20", .press(.init(physicalKey: "F20", modifiers: []))),
    ] as [(String, ActivationShortcut)])
    func text(text: String, shortcut: ActivationShortcut) throws {
        #expect(try ActivationShortcut(text: text) == shortcut && shortcut.text == text)
        let reversed = text.split(separator: "+").reversed().joined(separator: "+")
        if let key = shortcut.chord?.physicalKey, reversed != text {
            #expect(try ActivationShortcut(text: reversed.dropFirst(key.count + 1) + "+\(key)") == shortcut)
        }
    }

    @Test("A text that is no shortcut is refused with a sentence that helps", arguments: [
        ("", #"Must be a shortcut, such as "tap rightControl", "control+option+G" or "F13"."#),
        ("tap", #"Must be a shortcut, such as "tap rightControl", "control+option+G" or "F13"."#),
        ("Tap rightCommand", #"Must be a shortcut, such as "tap rightControl", "control+option+G" or "F13"."#),
        ("tap  rightCommand", #"Must be a shortcut, such as "tap rightControl", "control+option+G" or "F13"."#),
        ("tap leftCommand", "Only these keys can be tapped: rightCommand, rightOption, rightControl, rightShift."),
        ("tap rightCommand+K", "Only these keys can be tapped: rightCommand, rightOption, rightControl, rightShift."),
        ("control+cmd+K", "The modifiers are control, option, shift and command, each at most once."),
        ("control+control+K", "The modifiers are control, option, shift and command, each at most once."),
        ("control++K", "The modifiers are control, option, shift and command, each at most once."),
        ("K", "Use at least two modifiers, and one of them must be control or command. "
            + "Only F13 to F20 work without modifiers."),
        ("command+shift+4", "macOS uses this shortcut."),
    ])
    func refusals(text: String, sentence: String) { #expect(refusal(text) == sentence) }

    // MARK: Two shortcuts

    @Test("One shortcut does one thing, and one tap of a key is also the beginning of two")
    func twoShortcuts() {
        let taps = ActivationGestureModifier.allCases.flatMap { modifier in
            ActivationGestureTap.allCases.map { ActivationShortcut.tap(.init(modifier: modifier, tap: $0)) }
        }
        let presses = ["control+option+G", "control+option+H", "F13", "F14", "shift+F13"]
            .compactMap { try? ActivationShortcut(text: $0) }
        #expect(presses.count == 5)
        for grid in taps + presses {
            for quickMode in taps + presses {
                let isRefused = grid.tap == nil ? grid == quickMode : grid.tap?.modifier == quickMode.tap?.modifier
                let settings = try? ArpinoSettings.with([
                    "shortcuts.grid": .string(grid.text), "shortcuts.quickMode": .string(quickMode.text),
                ])
                #expect((settings == nil) == isRefused, "\(grid.text), \(quickMode.text)")
                if let settings {
                    #expect(settings.runtime.shortcuts == ActivationShortcuts(grid: grid, quickMode: quickMode))
                }
            }
        }
    }

    // MARK: On screen

    @Test("A shortcut is written as macOS writes it in a menu", arguments: [
        (KeyChord(physicalKey: "Space", modifiers: [.shift, .command]), "⇧⌘Space"),
        (KeyChord(physicalKey: "F5", modifiers: [.command, .shift, .option, .control]), "⌃⌥⇧⌘F5"),
        (KeyChord(physicalKey: "ArrowUp", modifiers: [.control, .option]), "⌃⌥↑"),
        (KeyChord(physicalKey: "Comma", modifiers: [.control, .command]), "⌃⌘,"),
        (KeyChord(physicalKey: "F13", modifiers: []), "F13"),
    ])
    func labels(chord: KeyChord, label: String) {
        #expect(chord.label == label)
        #expect(ActivationShortcut.press(chord).label == label)
        #expect(ActivationShortcut.press(chord).instruction == "Press \(label)")
    }

    @Test("A tap names its key, with the symbol in a list", arguments: [
        (ModifierActivationGesture.oneCommandTap, "Single-tap Right Command (⌘)", "Tap Right Command"),
        (.twoOptionTaps, "Double-tap Right Option (⌥)", "Tap Right Option twice"),
        (.init(modifier: .rightControl, tap: .singleTap), "Single-tap Right Control (⌃)", "Tap Right Control"),
        (.init(modifier: .rightShift, tap: .doubleTap), "Double-tap Right Shift (⇧)", "Tap Right Shift twice"),
    ])
    func tapLabels(tap: ModifierActivationGesture, label: String, instruction: String) {
        #expect(ActivationShortcut.tap(tap).label == label)
        #expect(ActivationShortcut.tap(tap).instruction == instruction)
    }
}

private extension Set<KeyModifier> {
    /// Every combination of the four modifiers that a shortcut can have.
    static let all = (0..<16).map { number in
        Set(KeyModifier.allCases.indices.filter { number >> $0 & 1 == 1 }.map { KeyModifier.allCases[$0] })
    }
}
