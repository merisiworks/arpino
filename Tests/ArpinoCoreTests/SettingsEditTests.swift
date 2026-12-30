import Foundation
import Testing
@testable import ArpinoCore

/// A change in the Settings window edits the text of the settings file. The file belongs to the person, so only the
/// changed value may change.
@Suite("Changes in a settings file")
struct SettingsEditTests {
    private func change(_ text: String, _ values: [SettingsPlace: JSONValue]) throws -> String {
        try SettingsDocument(text).changed(by: .values(values)).text
    }

    // MARK: - The text

    @Test("A new value replaces the old one. Comments, order and layout stay")
    func newValue() throws {
        let file = """
            // Keys for my Corne.
            {
              "nudge" : { "wasd":true, "step": 25 },  // slow and exact
              "drag": { "key": "Quote" },   /* next to Return */
              "grid": {
                "keys": [
                  "A R S T", // the home row
                  "D H P E",
                  "I O Q W", "F J G Y",
                ] },
            }
            """
        #expect(try change(file, [
            "nudge.step": 3, "drag": .null, "grid.keys": ["A R S T", "D H P E", "I O W Q", "F J G Y"],
        ]) == file.replacing("25", with: "3").replacing(#"{ "key": "Quote" }"#, with: "null")
            .replacing("I O Q W", with: "I O W Q"))
    }

    @Test("A key that the file does not have yet goes to the end of its object", arguments: [
        ("{}", "{\n  \"nudge\": { \"step\": 2 }\n}"),
        // An object on one line stays on one line.
        (#"{ "nudge": { "wasd": true } }"#, #"{ "nudge": { "wasd": true, "step": 2 } }"#),
        (#"{"nudge":{"wasd":true}}"#, #"{"nudge":{"wasd":true, "step": 2}}"#),
        (#"{ "nudge": {} }"#, #"{ "nudge": { "step": 2 } }"#),
        (#"{ "nudge": { } }"#, #"{ "nudge": { "step": 2 } }"#),
        (#"{ "nudge": { "wasd": true, } }"#, #"{ "nudge": { "wasd": true, "step": 2, } }"#),
        (#"{ "nudge": { "wasd": true /* W */ } }"#, #"{ "nudge": { "wasd": true, /* W */ "step": 2 } }"#),
        // In every other object it gets a line of its own.
        ("{\n    \"nudge\": {\n        \"wasd\": true\n    }\n}",
         "{\n    \"nudge\": {\n        \"wasd\": true,\n        \"step\": 2\n    }\n}"),
        ("{\n  \"nudge\": {\n    \"wasd\": true, // W\n  },\n}",
         "{\n  \"nudge\": {\n    \"wasd\": true, // W\n    \"step\": 2,\n  },\n}"),
        ("{\n  \"nudge\": {\n    \"wasd\": true // W\n  }\n}",
         "{\n  \"nudge\": {\n    \"wasd\": true, // W\n    \"step\": 2\n  }\n}"),
        ("{\n  \"nudge\": {\n    // nothing yet\n  }\n}",
         "{\n  \"nudge\": {\n    // nothing yet\n    \"step\": 2\n  }\n}"),
        ("{\r\n\t\"drag\": null\r\n}\r\n", "{\r\n\t\"drag\": null,\r\n\t\"nudge\": { \"step\": 2 }\r\n}\r\n"),
        ("{ \"drag\": null,\n  \"loupe\": {} }", "{ \"drag\": null,\n  \"loupe\": {},\n  \"nudge\": { \"step\": 2 } }"),
    ])
    func newKey(before: String, after: String) throws {
        #expect(try change(before, ["nudge.step": 2]) == after)
    }

    @Test("If a line would get longer than 100 characters, each key of its object gets a line of its own")
    func longLine() throws {
        let start = "{\n  \"actions\": { \"click\": \"F1\", \"doubleClick\": \"F2\", \"rightClick\": \"F3\", "
        #expect(try change(start + "\"confirm\": \"F4\" }\n}", ["actions.middleClick": "F5"]) == """
            {
              "actions": {
                "click": "F1",
                "doubleClick": "F2",
                "rightClick": "F3",
                "confirm": "F4",
                "middleClick": "F5"
              }
            }
            """)
    }

    @Test("Without one color, all other text stays: the other colors, each comment and the layout", arguments: [
        // On a line of its own.
        ("{\n  // look\n  \"lines\": \"#111111\",\n  // plate\n  \"labels\": \"#FFFFFF\"\n}",
         "{\n  // look\n  // plate\n  \"labels\": \"#FFFFFF\"\n}"),
        ("{\n  \"labels\": \"#FFFFFF\", // white\n\n  \"lines\": \"#111111\"\n}",
         "{\n  \"labels\": \"#FFFFFF\" // white\n\n}"),
        ("{\r\n  \"labels\": \"#FFFFFF\",\r\n  \"lines\": \"#111111\",\r\n}",
         "{\r\n  \"labels\": \"#FFFFFF\",\r\n}"),
        ("{\n  \"lines\":\n    \"#111111\",\n  \"labels\": \"#FFFFFF\"\n}", "{\n  \"labels\": \"#FFFFFF\"\n}"),
        // With a comment behind it.
        ("{\n  \"lines\": \"#111111\", // why\n  \"labels\": \"#FFFFFF\"\n}",
         "{\n  // why\n  \"labels\": \"#FFFFFF\"\n}"),
        ("{\n  \"labels\": \"#FFFFFF\",\n  \"lines\": \"#111111\" // why\n}",
         "{\n  \"labels\": \"#FFFFFF\"\n  // why\n}"),
        ("{ \"lines\": \"#111111\" /* why */, \"labels\": \"#FFFFFF\" }",
         "{ /* why */ \"labels\": \"#FFFFFF\" }"),
        // With another one on the same line.
        ("{ \"lines\": \"#111111\", \"labels\": \"#FFFFFF\" }", "{ \"labels\": \"#FFFFFF\" }"),
        ("{ \"labels\": \"#FFFFFF\", \"lines\": \"#111111\" }", "{ \"labels\": \"#FFFFFF\" }"),
        ("{\"labels\":\"#FFFFFF\",\"lines\":\"#111111\"}", "{\"labels\":\"#FFFFFF\"}"),
        ("{ \"labels\": \"#FFFFFF\", \"lines\": \"#111111\", }", "{ \"labels\": \"#FFFFFF\", }"),
        ("{ \"lines\": \"#111111\",\n  \"labels\": \"#FFFFFF\" }", "{\n  \"labels\": \"#FFFFFF\" }"),
        ("{ \"labels\": \"#FFFFFF\", // white\n  \"lines\": \"#111111\" }",
         "{ \"labels\": \"#FFFFFF\" // white\n  }"),
    ])
    func withoutOneColor(before: String, after: String) throws {
        func file(_ colors: String) -> String { "{ \"appearance\": { \"colors\": \(colors) } } // mine\n" }
        #expect(try change(file(before), ["appearance.colors": ["labels": "#FFFFFF"]]) == file(after))
    }

    @Test("Without any color of the person, only the comments are left in their object")
    func withoutColors() throws {
        let before = "{\n  \"appearance\": { \"colors\": {\n    // my look\n    \"lines\": \"#111111\",\n"
            + "    \"labels\": \"#FFFFFF\" } }\n}"
        #expect(try change(before, ["appearance.colors": [:]])
            == "{\n  \"appearance\": { \"colors\": {\n    // my look\n    } }\n}")
        #expect(try change(##"{ "appearance": { "colors": { "lines": "#111111" } } }"##, ["appearance.colors": [:]])
            == #"{ "appearance": { "colors": { } } }"#)
    }

    @Test("Several values can change at once, also in objects that the file does not have")
    func severalValues() throws {
        #expect(try change("{\n  \"drag\": null\n}\n", [
            "drag.key": "I", "appearance.highContrast.lineWidth": 3, "appearance.opacity": 0.7,
            "appearance.colors": ["moveMark": "#00FF00"],
        ]) == """
            {
              "drag": { "key": "I" },
              "appearance": {
                "colors": { "moveMark": "#00FF00" },
                "highContrast": { "lineWidth": 3 },
                "opacity": 0.7
              }
            }

            """)
    }

    @Test("A value that is in use already is not written, also if it is a default that the file leaves out")
    func sameValue() throws {
        let file = #"{ "nudge": { "step": 2.0 } }"#
        let same: [SettingsPlace: JSONValue] = [
            "nudge.step": 2, "nudge.wasd": false, "drag": ["gesture": "toggle", "key": "U"],
        ]
        #expect(try change(file, same) == file)
    }

    @Test("A change that breaks a rule is refused, and says why")
    func refusedChange() throws {
        let file = try SettingsDocument(#"{ "nudge": { "step": 2 } }"#)
        #expect(throws: SettingsProblems.self) { try file.changed(by: .values(["nudge.step": 0])) }
        do throws(SettingsProblems) {
            _ = try file.changed(by: .values(["actions.click": "N"]))
            Issue.record("The change was possible")
        } catch {
            #expect(error.all.map(\.message) == [#""N" is already used by actions.rightClick, which has its default."#])
            #expect(error.first.other == "actions.rightClick")
        }
        // Two keys can swap their jobs in one change.
        let swapped = try file.changed(by: .values(["actions.click": "N", "actions.rightClick": "Space"]))
        #expect(swapped.settings.runtime.actionKeys[.rightClick] == "Space")
    }

    // MARK: - A value that somebody else has changed since the person saw it

    /// What the person saw, what is in the file now, and what they choose.
    typealias Choice = (place: SettingsPlace, seen: String, now: String, chosen: JSONValue)

    /// Chooses a value for a file that has changed since the person saw it.
    private func choose(_ choice: Choice) throws -> SettingsDocument {
        let seen = try SettingsDocument(choice.seen).settings.values[choice.place]
        return try SettingsDocument(choice.now).changed(
            by: .values([choice.place: choice.chosen], seen: [choice.place: seen]))
    }

    @Test("A choice does not replace a value that is newer than the one that the person saw", arguments: [
        ("nudge.step", #"{ "nudge": { "step": 2 } }"#, #"{ "nudge": { "step": 7 } }"#, 5),
        // The old value is a choice too.
        ("nudge.step", #"{ "nudge": { "step": 2 } }"#, #"{ "nudge": { "step": 7 } }"#, 2),
        ("drag.key", "{}", #"{ "drag": null }"#, "I"),
        ("appearance.colors.border", "{}", ##"{ "appearance": { "colors": { "border": "#BB9966" } } }"##, "#AA8855"),
        ("appearance.colors.border", ##"{ "appearance": { "colors": { "border": "#BB9966" } } }"##, "{}", "#AA8855"),
        ("grid.keys", "{}", #"{ "grid": { "keys": ["2 S D F", "G H J K", "L Semicolon Q W", "E R T Y"] } }"#,
         ["1 S D F", "G H J K", "L Semicolon Q W", "E R T Y"]),
    ] as [Choice])
    func olderChoice(_ choice: Choice) throws {
        do {
            _ = try choose(choice)
            Issue.record("The newer value is gone")
        } catch let error as SettingsProblems {
            #expect(error.all.map(\.message) == ["This setting has another value now."])
            #expect(error.first.isConflict && error.first.place == choice.place)
        }
    }

    @Test("A choice counts if nobody has changed that very value, or if somebody has chosen the same", arguments: [
        ("nudge.step", #"{ "nudge": { "step": 2 } }"#, #"{ "nudge": { "step": 5 } }"#, 5),
        ("nudge.step", #"{ "nudge": { "step": 2 } }"#, #"{ "nudge": { "step": 2, "wasd": true } }"#, 5),
        ("drag.key", "{}", #"{ "drag": { "gesture": "hold" } }"#, "I"),
        ("appearance.colors.border", "{}", ##"{ "appearance": { "colors": { "lines": "#BB9966" } } }"##, "#AA8855"),
        // Another one of the 16 keys.
        ("grid.keys", "{}", #"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T 2"] } }"#,
         ["1 S D F", "G H J K", "L Semicolon Q W", "E R T 2"]),
    ] as [Choice])
    func choiceOfAFreeValue(_ choice: Choice) throws {
        #expect(try choose(choice).settings.values[choice.place] == choice.chosen)
    }

    @Test("A mistake in the file is no conflict, and a place that the person does not change takes no part")
    func noConflict() throws {
        let file = try SettingsDocument(#"{ "nudge": { "step": 7 } }"#)
        let problems = try #require(throws: SettingsProblems.self) {
            try file.changed(by: .values(["nudge.step": 0], seen: ["nudge.step": 7]))
        }
        #expect(!problems.first.isConflict)
        let changed = try file.changed(by: .values(["nudge.wasd": true], seen: ["nudge.step": 2, "nudge.wasd": false]))
        #expect(changed.settings.runtime.nudge.step == 7 && changed.settings.runtime.nudge.lettersAreOn)
    }

    @Test("Another grid key replaces only the letters of the old one, whatever the space between them")
    func oneGridKey() throws {
        let file = #"{ "grid": { "keys": ["  A   S D F ", "G  H J K", "L Semicolon Q W", "E R T Y"] } }"#
        let rows = try #require(try SettingsDocument(file).settings.values["grid.keys"])
        #expect(try change(file, ["grid.keys": rows.replacingGridKey(0, with: "1")])
            == file.replacing("  A ", with: "  1 "))
        #expect(try change(file, ["grid.keys": rows.replacingGridKey(9, with: "Quote")])
            == file.replacing("Semicolon", with: "Quote"))
        // Also if somebody has changed another key of the row since then.
        let edited = file.replacing("D F ", with: "D  2 ")
        #expect(try step(["grid.keys": rows.replacingGridKey(0, with: "1")], from: file, in: edited)
            == edited.replacing("  A ", with: "  1 "))
    }

    // MARK: - A step in a file that has changed

    /// Makes in the text of an editor the change that the Settings window has made in an older one.
    private func step(_ values: [SettingsPlace: JSONValue], from old: String, in edited: String) throws -> String {
        let old = try SettingsDocument(old)
        return try SettingsDocument(edited).changed(by: .step(from: old, to: old.changed(by: .values(values)))).text
    }

    @Test("Two people can change two of the 16 grid keys. The rows that nobody has changed keep their text")
    func twoGridKeys() throws {
        let old = #"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T Y"] } }"#
        let edited = old.replacing("E R T Y", with: "E R T 2").replacing("G H J K", with: "G  H  J  K")
        let mine: [SettingsPlace: JSONValue] = ["grid.keys": ["1 S D F", "G H J K", "L Semicolon Q W", "E R T Y"]]
        #expect(try step(mine, from: old, in: edited) == edited.replacing("A S D F", with: "1 S D F"))
        // Also two keys of one row.
        let sameRow = old.replacing("A S D F", with: "A S D 2")
        #expect(try step(mine, from: old, in: sameRow) == old.replacing("A S D F", with: "1 S D 2"))
        // But not the same key, unless both have chosen the same one.
        #expect(throws: SettingsProblems.self) { try step(mine, from: old, in: old.replacing("A S", with: "3 S")) }
        let done = old.replacing("A S", with: "1 S").replacing("T Y", with: "T 2")
        #expect(try step(mine, from: old, in: done) == done)
        // Together they must still be 16 different keys.
        #expect(throws: SettingsProblems.self) { try step(mine, from: old, in: old.replacing("T Y", with: "T 1")) }
    }

    @Test("A new gesture keeps the drag key of an editor, and a new key keeps its gesture")
    func dragKeyAndGesture() throws {
        let edited = #"{ "drag": { "key": "I", "gesture": "toggle" } }"#
        #expect(try step(["drag": ["key": "U", "gesture": "hold"]], from: "{}", in: edited)
            == edited.replacing("toggle", with: "hold"))
        #expect(try step(["drag.key": "I"], from: "{}", in: #"{ "drag": { "gesture": "hold" } }"#)
            == #"{ "drag": { "gesture": "hold", "key": "I" } }"#)
        #expect(throws: SettingsProblems.self) { try step(["drag": .null], from: "{}", in: edited) }
    }

    @Test("A value that an editor has changed too is not replaced, and the sentence says so")
    func sameSettingTwice() throws {
        do throws(SettingsProblems) {
            _ = try SettingsDocument("{\n  \"nudge\": { \"step\": 6 }\n}").changed(by: .step(
                from: SettingsDocument(#"{ "nudge": { "step": 2 } }"#),
                to: SettingsDocument(#"{ "nudge": { "step": 3 } }"#)))
            Issue.record("The step was possible")
        } catch {
            #expect(error.all.map(\.description) == ["Line 2, nudge.step: This setting has another value now."])
        }
    }

    // MARK: - Undo

    @Test("Undo gives back the file as it was, and Redo the change")
    func undo() throws {
        let before = try SettingsDocument("{ \"nudge\": { \"step\": 2 } } // mine\n")
        let after = try before.changed(by: .values(["nudge.step": 5, "loupe.enabled": true]))
        let undone = try after.changed(by: .step(from: after, to: before))
        #expect(undone == before && undone.settings == before.settings)
        #expect(try undone.changed(by: .step(from: before, to: after)) == after)
    }

    @Test("If another program has changed the file since then, Undo takes back only its own values")
    func undoAfterAnotherChange() throws {
        let before = try SettingsDocument(#"{ "nudge": { "step": 2 } }"#)
        let after = try before.changed(by: .values(["nudge.step": 5, "drag": .null]))
        let edited = try SettingsDocument(
            "{ \"nudge\": { \"step\": 5 }, \"drag\": null, // new\n  \"loupe\": {\"enabled\": true} }")
        #expect(try edited.changed(by: .step(from: after, to: before)).text == """
            { "nudge": { "step": 2 }, "drag": { "key": "U", "gesture": "toggle" }, // new
              "loupe": {"enabled": true} }
            """)
    }

    @Test("Undo of one color or of the drag key keeps the other colors and the gesture that somebody has changed since")
    func undoInsideOneSetting() throws {
        let before = try SettingsDocument(
            ##"{ "appearance": { "colors": { "lines": "#111111", "labels": "#FFFFFF" } } }"##)
        let after = try before.changed(by: .values([
            "appearance.colors": ["lines": "#222222", "labels": "#FFFFFF", "moveMark": "#00FF00"], "drag.key": "I",
        ]))
        let edited = try after.changed(by: .values([
            "appearance.colors": ["lines": "#222222", "moveMark": "#00FF00", "dragMark": "#FF0000"],
            "drag.gesture": "hold",
        ]))
        let undone = try edited.changed(by: .step(from: after, to: before))
        #expect(undone.settings.values["appearance.colors"] == ["lines": "#111111", "dragMark": "#FF0000"])
        #expect(undone.settings.values["drag"] == ["key": "U", "gesture": "hold"])
        #expect(try undone.changed(by: .step(from: before, to: after)).settings == edited.settings)
    }

    @Test("A setting that somebody has changed since keeps its value, and nothing of the step goes back", arguments: [
        ("nudge.step", 7), ("grid.keys", ["F D A S", "G H J K", "L Semicolon Q W", "E R T Y"]),
        ("drag", ["key": "Quote", "gesture": "toggle"]),
    ] as [(SettingsPlace, JSONValue)])
    func conflictingUndo(place: SettingsPlace, value: JSONValue) throws {
        let before = SettingsDocument.new
        let after = try before.changed(by: .values([
            "nudge.step": 5, "grid.keys": ["F D S A", "G H J K", "L Semicolon Q W", "E R T Y"], "drag": .null,
        ]))
        let edited = try after.changed(by: .values([place: value]))
        do throws(SettingsProblems) {
            _ = try edited.changed(by: .step(from: after, to: before))
            Issue.record("The step went back")
        } catch {
            #expect(error.all.map(\.message) == ["This setting has another value now."] && error.first.place == place)
        }
        // A value that is back already is no conflict.
        let restored = try after.changed(by: .values([place: before.settings.values[place] ?? .null]))
        #expect(try restored.changed(by: .step(from: after, to: before)).settings == before.settings)
    }

    @Test("Undo of a new color keeps the color of an editor with its comment")
    func undoBesideAComment() throws {
        let before = try SettingsDocument("{\n  \"appearance\": {\n    \"colors\": {\n    }\n  }\n}\n")
        let after = try before.changed(by: .values(["appearance.colors": ["lines": "#222222"]]))
        let edited = try SettingsDocument(after.text.replacing("\"#222222\"\n", with: """
            "#222222",
                  // The small ones are darker.
                  "smallLines": "#111111"

            """))
        #expect(try edited.changed(by: .step(from: after, to: before)).text
            == before.text.replacing("{\n    }", with: "{\n      // The small ones are darker.\n"
                + "      \"smallLines\": \"#111111\"\n    }"))
    }

    @Test("An Undo cannot take the text of an import out of a file that has changed since, and says so")
    func undoOfOtherComments() throws {
        let before = try SettingsDocument("{ } // mine"), imported = try SettingsDocument("{ } // yours")
        let undo = SettingsChange.step(from: imported, to: before)
        #expect(try imported.changed(by: undo) == before)
        let edited = try imported.changed(by: .values(["loupe.enabled": true]))
        do throws(SettingsProblems) {
            _ = try edited.changed(by: undo)
            Issue.record("The step was possible")
        } catch {
            #expect(error.all.map(\.message) == ["The import has changed only the text of the file, and no setting."])
        }
    }

    @Test("An import replaces the whole file, and Undo brings it back")
    func importedFile() throws {
        let before = try SettingsDocument("{ \"drag\": null } // mine")
        let imported = try SettingsDocument("{ \"nudge\": { \"step\": 9 } }")
        let after = try before.changed(by: .file(imported))
        #expect(after == imported && after.settings.runtime.dragControl == .defaults)
        #expect(try after.changed(by: .step(from: after, to: before)) == before)
    }

    // MARK: - Every setting

    /// Another value for every setting. They are valid together, and also each one with the defaults for the rest.
    private static let others: [SettingsPlace: JSONValue] = {
        var values: [SettingsPlace: JSONValue] = [
            "schemaVersion": 1,
            "shortcuts.grid": "F13", "shortcuts.quickMode": .null, "shortcuts.freeMode": "doubleTap rightShift",
            "shortcuts.pause": "control+option+shift+command+P",
            "grid.keys": ["F D S A", "K J H G", "W Q Semicolon L", "Y T R E"], "grid.repeatKey": "P",
            "nudge.step": 20, "nudge.wasd": true, "nudge.holdMilliseconds": 250,
            "drag": ["key": "Quote", "gesture": "hold"],
            "freeMode.speed": 900.5, "freeMode.easeInMilliseconds": 0, "freeMode.scrollLines": 1,
            "freeMode.scrollSpeed": 1e3, "freeMode.closeAfterSeconds": 0,
            "controls.guided": false, "controls.moveToOnlyControl": false, "controls.askChromiumApps": false,
            "loupe.enabled": true, "loupe.magnification": 2.2,
            "appearance.colorway": "gorp", "appearance.opacity": 0.75, "appearance.translucent": false,
            "appearance.hints": false, "appearance.animations": false, "appearance.edgeGlow": false,
            "appearance.fontSize": 18, "appearance.lineWidth": 2.5, "appearance.cellLineWidth": 0.1,
            "appearance.markSize": 24, "appearance.markLineWidth": 3,
            "appearance.colors": ["labels": "#FFFFFF", "moveMark": "#00FF0080"],
            "appearance.highContrast.lineWidth": 4, "appearance.highContrast.cellLineWidth": 2,
            "appearance.highContrast.colors": ["foundControl": "#FFFFFF"],
        ]
        let actions = ActionCommand.allCases.map(\.settingsPlace), freeMode = FreeModeJob.allCases.map(\.settingsPlace)
        let functionKeys = KeyNames.all.filter { $0.hasPrefix("F") && $0 != "F" && $0 != "F13" }
        for (place, key) in zip(actions, functionKeys) { values[place] = .string(key) }
        for (place, key) in zip(freeMode, KeyNames.digits + ["Minus", "Equal", "Grave", "B", "C", "V", "X"]) {
            values[place] = .string(key)
        }
        return values
    }()

    /// A file without settings, one with all of them, and one that nobody has laid out.
    private static let files = ["{}", SettingsSchema.defaults, SettingsRules.defaults.line, "{ // empty\n}\n"]

    @Test("Every setting can change in every file, alone and with all others, and changes nothing else",
          arguments: files)
    func everySetting(file: String) throws {
        #expect(Set(Self.others.keys) == Set(SettingsRules.places))
        let before = try SettingsDocument(file), all = try before.changed(by: .values(Self.others))
        #expect(before.settings == .defaults)
        for (place, value) in Self.others {
            #expect(all.settings.values[place] == value, "\(place)")
            let one = try before.changed(by: .values([place: value]))
            let wanted = before.settings.values.setting(value, at: place)
            #expect(one.settings.values == wanted, "\(place)")
            // The file has changed in between, so only the value can go back.
            let edited = try one.changed(by: .values(["schemaVersion": 1, "$schema": "other"]))
            #expect(try edited.changed(by: .step(from: one, to: before)).settings.values[place]
                == before.settings.values[place], "\(place)")
        }
        // The comments of the file are all still there.
        func comments(_ text: String) -> Int { text.split(separator: "\n").count { $0.contains("//") } }
        #expect(comments(all.text) == comments(file))
    }
}
