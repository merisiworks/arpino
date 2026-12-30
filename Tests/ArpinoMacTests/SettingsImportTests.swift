import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@MainActor
@Suite("Import and export of the settings")
struct SettingsImportTests {
    private let chosen = """
        {
          // From my other Mac.
          "shortcuts": { "freeMode": "F13" },
          "controls": { "guided": false },
          "grid": { "keys": ["1 2 3 4", "Q W E R", "A S D F", "Z H J K"] },
          "actions": { "doubleClick": "O" },
          "drag": null,
          "appearance": {
            "opacity": 0.8, "markSize": 20,
            "colors": { "labels": "#FFFFFF", "status": "#FFFFFF", "border": "#BB9966", "clickMark": "#FF9966" }
          }
        }
        """

    private func `import`(_ text: String, as name: String = "mine.json", by person: SettingsPerson) async throws {
        let path = person.folder.home + "/" + name
        try person.folder.write(text, to: path)
        await person.editor.readImport(from: URL(filePath: path))
        person.layOut()
    }

    @Test("Before an import, the person sees what changes, in the words of the window")
    func listOfChanges() async throws {
        let person = try await SettingsPerson("{}")
        try await `import`(chosen, by: person)
        let file = try #require(person.editor.importedFile)
        #expect(file.name == "mine.json" && person.settings == .defaults)
        #expect(file.changes(from: .defaults).map { [$0.title, $0.old, $0.new] } == [
            ["Shortcuts in every app: Free Mode", "Off", "F13"],
            ["Grid keys", "A S D F G H J K L ; Q W E R T Y", "1 2 3 4 Q W E R A S D F Z H J K"],
            ["Action keys: Double-click", "Z", "O"],
            ["Drag key", "U. Tap to pick up, tap to drop", "Off"],
            ["Target guidance", "Guided", "Off"],
            ["Appearance: Grid opacity", "50 %", "80 %"],
            ["appearance.markSize", "16", "20"],
            ["Appearance: Colors", "Those of the colorway", "Labels #FFFFFF, border #BB9966, clickMark #FF9966"],
        ])
    }

    @Test("An import is one step, also over a file with an error",
          arguments: [#"{ "nudge": { "step": 3 } }"#, "{ half"])
    func use(old: String) async throws {
        let person = try await SettingsPerson(old)
        let before = person.settings
        try await `import`(chosen, by: person)
        person.editor.use(try #require(person.editor.importedFile))
        #expect(person.editor.importedFile == nil)
        #expect(try SettingsDocument(chosen).settings == person.settings)
        #expect(!person.announcements.contains { $0.hasPrefix("Imported") }, "It is not in the file yet")
        await person.waitForTheFile()
        #expect(person.shows("Imported “mine.json”. Command-Z takes it back. The old file is still there, as "
            + "“config.json.before-import”."))
        #expect(person.folder.text() == chosen && person.title(of: .undo) == "Undo Import Settings")
        person.choose(.undo)
        await person.waitForTheFile()
        // Undo gives back the settings that were in use, and the copy has the text.
        #expect(person.settings == before && person.editor.pane == .general)
        #expect(person.folder.text(of: person.folder.path + ".before-import") == old)
    }

    @Test("A number that was refused before an import is gone after it, and the next one counts")
    func refusedNumber() async throws {
        let person = try await SettingsPerson(#"{ "loupe": { "enabled": true } }"#)
        try person.type("9", in: "loupe.magnification")
        try person.press(.keyReturn, "\r")
        #expect(try person.editor.typed.count == 1 && person.text(in: "loupe.magnification") == "9")
        try await `import`(#"{ "loupe": { "enabled": true, "magnification": 2 } }"#, by: person)
        person.editor.use(try #require(person.editor.importedFile))
        await person.waitForTheFile()
        #expect(try person.text(in: "loupe.magnification") == "2")
        #expect(person.title(of: .undo) == "Undo Import Settings")
        try person.type("1.8", in: "loupe.magnification")
        try person.press(.keyReturn, "\r")
        #expect(person.settings.loupe.magnification == 1.8 && person.store.problem == nil)
    }

    @Test("An import of the same text changes nothing, and Command-Z belongs to the change before it")
    func sameText() async throws {
        let person = try await SettingsPerson("{}")
        try person.store.change(.values(["controls.guided": false]), name: "Change Target Guidance")
        await person.waitForTheFile()
        try await `import`(try #require(person.folder.text()), by: person)
        let sentence = "“mine.json” is the same as your settings file, so nothing has changed."
        #expect(person.editor.importedFile == nil && person.shows(sentence) && person.announcements == [sentence])
        #expect(person.title(of: .undo) == "Undo Change Target Guidance")
    }

    @Test("An import with the same settings and other text is a step")
    func sameSettings() async throws {
        let person = try await SettingsPerson("{}")
        try await `import`("{ // My settings.\n}", by: person)
        let file = try #require(person.editor.importedFile)
        #expect(file.changes(from: person.settings).isEmpty)
        person.editor.use(file)
        await person.waitForTheFile()
        #expect(person.shows("Imported “mine.json”. Command-Z takes it back. The old file is still there, as "
            + "“config.json.before-import”."))
        person.choose(.undo)
        await person.waitForTheFile()
        #expect(person.folder.text() == "{}")
    }

    @Test("If an import makes the first file with the settings in use, the window does not promise an Undo")
    func firstFile() async throws {
        let person = try await SettingsPerson()
        try await `import`(SettingsDocument.new.text, by: person)
        person.editor.use(try #require(person.editor.importedFile))
        await person.waitForTheFile()
        #expect(person.folder.text() == SettingsDocument.new.text && person.shows("Imported “mine.json”."))
        #expect(person.title(of: .undo) == nil)
    }

    @Test("A file with an error is not imported, and the window says where the error is", arguments: [
        ("{\n  \"nudge\": { \"step\": \"far\" }\n}", "Line 2, nudge.step: Must be a whole number from 1 to 100."),
        ("", nil),
    ] as [(String, String?)])
    func refused(text: String, reason: String?) async throws {
        let person = try await SettingsPerson("{}")
        try await `import`(text, by: person)
        #expect(person.editor.importedFile == nil && person.settings == .defaults)
        let sentence = try #require(person.announcements.last)
        #expect(sentence.hasPrefix("Couldn't import “mine.json”. \(reason ?? "")") && person.shows(sentence))
    }

    @Test("If the chosen file cannot be read, the reason is about that file, and not about the settings file")
    func unreadable() async throws {
        let person = try await SettingsPerson("{}"), home = person.folder.home
        try FileManager.default.createDirectory(atPath: home + "/folder", withIntermediateDirectories: true)
        try person.folder.write(String(repeating: " ", count: 64 * 1024 + 1), to: home + "/large.json")
        for (name, reason) in [
            ("nothing", "macOS can't open it: No such file or directory."), ("folder", "It is not an ordinary file."),
            ("large.json", "It is larger than 64 KB."),
        ] {
            await person.editor.readImport(from: URL(filePath: home + "/" + name))
            #expect(person.announcements.last == "Couldn't import “\(name)”. \(reason)")
        }
    }

    @Test("An export is the text of the settings file, with its comments")
    func export() async throws {
        let person = try await SettingsPerson(chosen)
        #expect(try await ExportedSettings(text: person.store.document.data).exported(as: .json) == Data(chosen.utf8))
    }
}
