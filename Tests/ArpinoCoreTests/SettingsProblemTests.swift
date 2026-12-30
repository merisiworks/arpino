import Foundation
import Testing
@testable import ArpinoCore

/// What Arpino says about a settings file that it cannot use. `JSONParserTests` has the sentences for a text that is no
/// JSON, and `KeyJobTests` compares the check of the keys with the same rule in other words.
@Suite("Mistakes in a settings file")
struct SettingsProblemTests {
    private static let aKeyName = #"Must be a key name, such as "O", "Quote" or "F13"."#
    private static let fourRows = "Must be four rows of four key names, "
        + #"such as ["A S D F", "G H J K", "L Semicolon Q W", "E R T Y"]."#

    @Test("Each mistake has its place and one sentence that says what to do", arguments: [
        // The file and its names.
        ("[]", "Line 1: Must be an object, in { }."),
        (#"{ "nudge": [] }"#, "Line 1, nudge: Must be an object, in { }."),
        (#"{ "drag": "U" }"#, "Line 1, drag: Must be null or an object, in { }."),
        (#"{ "loupe": { "zoom": 2 } }"#,
         "Line 1, loupe.zoom: Arpino does not know this key. The keys here are enabled, magnification."),
        // This key would make the text in Terminal red.
        (#"{ "loupe": { "\u001b[31m": 2 } }"#,
         #"Line 1, loupe.\u001b[31m: Arpino does not know this key. The keys here are enabled, magnification."#),
        (#"{ "nudge": { "step": 2, "step": 3 } }"#, "Line 1, nudge.step: This key is in the file twice."),
        (#"{ "nudge": { "step": 2, "st\u0065p": 3 } }"#, "Line 1, nudge.step: This key is in the file twice."),

        // Values.
        (#"{ "$schema": 1 }"#, "Line 1, $schema: Must be text in double quotes, with at most 1000 characters."),
        (#"{ "nudge": { "wasd": "true" } }"#, "Line 1, nudge.wasd: Must be true or false."),
        (#"{ "nudge": { "wasd": 1 } }"#, "Line 1, nudge.wasd: Must be true or false."),
        (#"{ "nudge": { "wasd": null } }"#, "Line 1, nudge.wasd: Must be true or false."),
        (#"{ "freeMode": { "speed": "1" } }"#, "Line 1, freeMode.speed: Must be a number more than 0, up to 10000."),
        (#"{ "freeMode": { "speed": 0 } }"#, "Line 1, freeMode.speed: Must be a number more than 0, up to 10000."),
        (#"{ "nudge": { "step": 0 } }"#, "Line 1, nudge.step: Must be a whole number from 1 to 100."),
        (#"{ "nudge": { "holdMilliseconds": 200.5 } }"#,
         "Line 1, nudge.holdMilliseconds: Must be a whole number from 100 to 1000."),
        (#"{ "loupe": { "magnification": 2.6 } }"#, "Line 1, loupe.magnification: Must be a number from 1.1 to 2.5."),
        (#"{ "drag": { "gesture": "tap" } }"#, #"Line 1, drag.gesture: Must be "toggle" or "hold"."#),
        (##"{ "appearance": { "colors": { "lines": "#00GG00" } } }"##,
         ##"Line 1, appearance.colors.lines: Must be a color such as "#22D3EE" or "#22D3EE80"."##),

        // Keys.
        (#"{ "actions": { "click": "w" } }"#, "Line 1, actions.click: \(aKeyName)"),
        (#"{ "actions": { "click": "KeypadEnter" } }"#, "Line 1, actions.click: \(aKeyName)"),
        (#"{ "actions": { "click": "Escape" } }"#, #"Line 1, actions.click: "Escape" already closes the open mode."#),
        (#"{ "freeMode": { "keys": { "scrollLeft": "G" } } }"#,
         #"Line 1, freeMode.keys.scrollLeft: "G" already goes back to the grid."#),
        (#"{ "drag": { "key": "A" } }"#, #"Line 1, drag.key: "A" is already a grid key."#),
        (#"{ "grid": { "repeatKey": "X" } }"#,
         #"Line 1, grid.repeatKey: "X" is already used by actions.middleClick, which has its default."#),
        (#"{ "actions": { "middleClick": "I" }, "grid": { "repeatKey": "I" } }"#,
         #"Line 1, grid.repeatKey: "I" is already used by actions.middleClick."#),
        (#"{ "grid": { "keys": "A S D F" } }"#, "Line 1, grid.keys: \(fourRows)"),
        (#"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q", "E R T Y"] } }"#,
         "Line 1, grid.keys: \(fourRows)"),
        (#"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T F5"] } }"#,
         #"Line 1, grid.keys: Must be a letter, a digit or a punctuation key, such as "O" or "Quote"."#),
        (#"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T A"] } }"#,
         #"Line 1, grid.keys: "A" is already a grid key."#),
        (#"{ "grid": { "keys": ["M S D F", "G H J K", "L Semicolon Q W", "E R T Y"] } }"#,
         #"Line 1, grid.keys: "M" already goes to Free Mode."#),

        // Shortcuts. `ActivationShortcutTests` has the rules for one of them.
        (#"{ "shortcuts": { "grid": null } }"#,
         #"Line 1, shortcuts.grid: Must be a shortcut, such as "tap rightControl", "control+option+G" or "F13"."#),
        (#"{ "shortcuts": { "pause": "tap rightControl" } }"#,
         #"Line 1, shortcuts.pause: Must be a shortcut, such as "control+option+command+P" or "F13"."#),
        (#"{ "shortcuts": { "pause": "P" } }"#,
         "Line 1, shortcuts.pause: Use at least two modifiers, and one of them must be control or command. "
             + "Only F13 to F20 work without modifiers."),
        (#"{ "shortcuts": { "pause": "control+option+p" } }"#,
         #"Line 1, shortcuts.pause: Must be a shortcut, such as "control+option+command+P" or "F13"."#),
        (#"{ "shortcuts": { "grid": "doubleTap rightOption" } }"#,
         #"Line 1, shortcuts.grid: "rightOption" is already used by shortcuts.quickMode, which has its default."#),
        (#"{ "shortcuts": { "grid": "control+option+G", "quickMode": "option+control+G" } }"#,
         "Line 1, shortcuts.quickMode: This shortcut is already used by shortcuts.grid."),
        (#"{ "shortcuts": { "freeMode": "control+option+command+P" } }"#,
         "Line 1, shortcuts.freeMode: This shortcut is already used by shortcuts.pause, which has its default."),
        // Alone, F13 opens a mode from inside every other one, so it can have no job there.
        (#"{ "shortcuts": { "grid": "F13" }, "freeMode": { "keys": { "up": "F13" } } }"#,
         #"Line 1, freeMode.keys.up: "F13" is already used by shortcuts.grid."#),
        (#"{ "shortcuts": { "grid": "F13", "pause": "F13" } }"#,
         #"Line 1, shortcuts.pause: "F13" is already used by shortcuts.grid."#),

        // Contrast.
        (##"{ "appearance": { "colors": { "border": "#0E7490" } } }"##,
         "Line 1, appearance.colors.border: The contrast of outline on border is 3.7, but must be at least 4.5."),
        (##"{ "appearance": { "highContrast": { "colors": { "status": "#64748B" } } } }"##,
         "Line 1, appearance.highContrast.colors.status: "
             + "The contrast of status on labelPlate is 4.4, but must be at least 7."),
    ])
    func sentences(file: String, sentence: String) {
        #expect(SettingsDocument.problems(in: file).map(\.description) == [sentence])
    }

    /// The settings that have one key or one shortcut.
    private static let keyPlaces = SettingsRules.places.map { $0 == "drag" ? "drag.key" : $0 }.filter { place in
        place == "grid.repeatKey" || (["shortcuts", "actions", "drag", "freeMode.keys"] as [SettingsPlace])
            .contains(where: place.isIn)
    }

    @Test("Arpino accepts the keys and shortcuts that it suggests in each place", arguments: keyPlaces)
    func suggestions(place: SettingsPlace) throws {
        func problems(_ text: String) -> [String] {
            do throws(SettingsProblems) {
                _ = try SettingsDocument.new.changed(by: .values([place: .string(text)]))
                return []
            } catch { return error.all.map(\.message) }
        }
        let sentence = try #require(problems("?").first)
        let suggested = sentence.matches(of: /"([^"]+)"/).map { String($0.1) }
        #expect(suggested.count >= 2)
        for text in suggested { #expect(problems(text) == [], "\(place) \(text)") }
    }

    @Test("The text of the schema's address counts as the JSON Schema counts it")
    func longText() {
        #expect(SettingsDocument.problems(in: #"{ "$schema": "\#(String(repeating: "x", count: 1_000))" }"#).isEmpty)
        // An accent of its own is one more character.
        let long = String(repeating: "e\u{301}", count: 501)
        #expect(!SettingsDocument.problems(in: #"{ "$schema": "\#(long)" }"#).isEmpty)
    }

    @Test("In a file for another version, only the version counts, because its keys can be different",
          arguments: ["2", "1.5", "0", "-1", "9007199254740993", #""1""#, "null"])
    func otherVersion(version: String) {
        #expect(SettingsDocument.problems(in: #"{ "other": 1, "schemaVersion": \#(version) }"#).map(\.description)
            == ["Line 1, schemaVersion: Must be 1."])
    }

    /// Nobody checks the first `nudge`, because the second one replaces it.
    @Test("All mistakes are found at once, in the order of the file, and the place is that of the key")
    func order() {
        let found = SettingsDocument.problems(in: """
            // My settings
            {
              "nudge": { "extra": 1, "step": 0 },
              "shortcuts": {
                "grid": "command+Q"
              },
              "nudge": { "wasd": 2 },
              "freeMode": { "keys": { "slow": "D" }, "speed":
                "fast" },
              /* é */ "loupe": 1
            }
            """)
        #expect(found.map { "\($0.line):\($0.column) \($0.place.map(\.description) ?? "")" } == [
            "5:5 shortcuts.grid", "7:3 nudge", "7:14 nudge.wasd", "8:27 freeMode.keys.slow", "8:42 freeMode.speed",
            "10:11 loupe",
        ])
    }

    @Test("Lines are counted as in an editor, whatever ends them, and a byte order mark has no column", arguments: [
        ("{\n\n  \"a\": 1 }", "3:3"), ("{\r\n\r\n  \"a\": 1 }", "3:3"), ("{\r\r  \"a\": 1 }", "3:3"),
        ("\u{FEFF}{ \"a\": 1 }", "1:3"), ("// é 👨‍👩‍👧\n/* é 👨‍👩‍👧 */ { \"a\": 1 }", "2:13"),
        ("{ \"a\"", "1:6"), ("{\n", "2:1"),
    ])
    func lines(file: String, place: String) {
        #expect(SettingsDocument.problems(in: file).map { "\($0.line):\($0.column)" } == [place])
    }

    @Test("Of thousands of mistakes, a person gets the first hundred, at once", .timeLimit(.minutes(1)))
    func manyMistakes() throws {
        for text in ["\n", ""] {
            let file = "{" + String(repeating: "\"a\": 1,\(text)", count: 7_000) + "}"
            do throws(SettingsProblems) {
                _ = try SettingsDocument(Data(file.utf8))
                Issue.record("The file has no mistake")
            } catch {
                #expect(error.all.count == SettingsCheck.mostProblems && error.others == 6_900)
                // The first key is not one too many.
                #expect(error.first.line == (text.isEmpty ? 1 : 2) && error.all.last?.line == (text.isEmpty ? 1 : 101))
            }
        }
    }

    @Test("A problem names the other setting that has the key, for a window that can swap the two")
    func otherSetting() {
        func other(_ file: String) -> [SettingsPlace?] { SettingsDocument.problems(in: file).map(\.other) }
        #expect(other(#"{ "drag": { "key": "Z" } }"#) == ["actions.doubleClick"])
        #expect(other(#"{ "drag": { "key": "A" } }"#) == ["grid.keys"])
        #expect(other(#"{ "drag": { "key": "B" } }"#) == [nil])
        #expect(other(#"{ "shortcuts": { "freeMode": "tap rightCommand" } }"#) == ["shortcuts.grid"])
    }

    // MARK: - Contrast

    /// The contrast problems of a file with these colors for one look, by their settings.
    private func hardToRead(_ look: String, _ colors: String) -> [String] {
        SettingsDocument.problems(in: #"{ "appearance": { \#(look){ \#(colors) } } }"#)
            .compactMap { $0.place?.description.split(separator: ".").last.map(String.init) }
    }

    @Test("Text needs a contrast of 4.5, and 7 with Increase Contrast. The limits count without rounding")
    func contrastLimits() {
        for (look, readable, unreadable) in [
            (#""colors": "#, "#767676", "#777777"),
            (#""highContrast": { "colors": "#, "#595959", "#5A5A5A"),
        ] {
            let close = look.contains("high") ? " }" : ""
            func found(_ plate: String) -> [SettingsProblem] {
                let colors = ##"{ "labels": "#FFFFFF", "status": "#FFFFFF", "labelPlate": "\##(plate)" }"##
                return SettingsDocument.problems(in: "{ \"appearance\": { \(look)\(colors)\(close) } }")
            }
            #expect(found(readable).isEmpty)
            let problems = found(unreadable)
            #expect(problems.count == 2 && problems.allSatisfy { $0.message.contains("on labelPlate") })
        }
    }

    @Test("A low contrast is a problem of the last of its colors in the file")
    func placeOfALowContrast() {
        #expect(hardToRead(#""colors": "#, ##""labelPlate": "#FFFFFF""##) == ["labelPlate", "labelPlate"])
        #expect(hardToRead(#""colors": "#, ##""labelPlate": "#FFFFFF", "labels": "#F8FAFC""##)
                == ["labelPlate", "labels"])
        // The plate lets the backdrop through.
        #expect(hardToRead(#""colors": "#, ##""labelPlate": "#00000000", "backdrop": "#FFFFFF""##)
            == ["backdrop", "backdrop", "backdrop"])
    }

    @Test("A color that is no color hides only the problems that need it")
    func brokenColor() {
        #expect(hardToRead(#""colors": "#, ##""labels": "red", "status": "#000000""##) == ["labels", "status"])
    }
}
