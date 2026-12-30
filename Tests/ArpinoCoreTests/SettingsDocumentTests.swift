import Foundation
import Testing
@testable import ArpinoCore

@Suite("The settings file")
struct SettingsDocumentTests {
    @Test("Every key is optional: an empty object is a complete file")
    func emptyObject() throws {
        #expect(try SettingsDocument("{}").settings == .defaults)
        let emptyGroups = #"{ "nudge": {}, "appearance": { "highContrast": { "colors": {} } } }"#
        #expect(try SettingsDocument(emptyGroups).settings == .defaults)
    }

    @Test("The file that Arpino makes changes no setting. It names the JSON Schema for the person's editor")
    func newFile() {
        let values = SettingsDocument.new.settings.values
        #expect(SettingsRules.places.allSatisfy { values[$0] == SettingsRules.defaults[$0] })
        #expect(SettingsDocument.new.text == """
            {
              "$schema": "https://raw.githubusercontent.com/merisiworks/arpino/main/docs/config.schema.json",
              "schemaVersion": 1
            }

            """)
    }

    @Test("The defaults that Arpino prints are a file with every key, and they are the defaults")
    func printedDefaults() throws {
        let file = try JSONParser.parse(Data(SettingsSchema.defaults.utf8))
        #expect(file.value == SettingsRules.defaults.setting(.string(SettingsSchema.address), at: "$schema"))
        #expect(SettingsSchema.defaults.split(separator: "\n").allSatisfy { $0.count <= 120 })
    }

    @Test("Every setting has a sentence that says what it does")
    func descriptions() {
        func check(_ keys: [SettingsKey]) {
            for key in keys {
                #expect(key.description.hasSuffix(".") && !key.description.contains("  "), "\(key.name)")
                check(key.rule.keys)
            }
        }
        check(SettingsRules.all)
    }

    @Test("The file is at most 64 KB")
    func largestFile() throws {
        let largest = "{}" + String(repeating: "\n", count: SettingsDocument.maximumBytes - 2)
        #expect(throws: Never.self) { try SettingsDocument(largest) }
        #expect(SettingsDocument.problems(in: largest + "\n").map(\.description)
            == ["Line 1: The file must be 64 KB or smaller."])
    }

    // MARK: - The repository

    @Test("The JSON Schema in the repository is the one that Arpino prints")
    func schema() throws {
        let file = try String(
            contentsOf: RepositoryFiles.root.appending(path: "docs/config.schema.json"), encoding: .utf8)
        #expect(file == SettingsSchema.json, "Run: Arpino schema > docs/config.schema.json")
    }

    @Test("With the JSON Schema, an editor accepts the same rows of grid keys as Arpino")
    func gridRowsInTheSchema() throws {
        let schema = try JSONParser.parse(Data(SettingsSchema.json.utf8)).value
        guard case .string(let pattern) = schema["properties.grid.properties.keys.items.pattern"] else {
            Issue.record("The schema has no pattern for a row")
            return
        }
        let rows = (KeyNames.all + ["Escape", "Zoo", "a", ""]).map { "\($0) S D F" }
            + ["  A   S D F ", "A S D", "A S D F G", "A\\tS D F", "", "    "]
        let differences = rows.filter { row in
            let file = #"{ "grid": { "keys": ["\#(row)", "G H J K", "L Semicolon Q W", "E R T Y"] } }"#
            // The schema does not know that a key has a job already, unless no setting can change this job.
            let isRefused = SettingsDocument.problems(in: file).contains { problem in
                problem.message.hasPrefix("Must be")
                    || KeyNames.fixedJobs.values.contains { problem.message.contains($0) }
            }
            return isRefused == (row.range(of: pattern, options: .regularExpression) != nil)
        }
        #expect(differences == [])
    }

    @Test("With the JSON Schema, an editor accepts the same shortcuts as Arpino. It only does not know those of macOS")
    func shortcutsInTheSchema() throws {
        func refusal(_ text: String) -> String? {
            do { _ = try ActivationShortcut(text: text) } catch { return error.message }
            return nil
        }
        let schema = try JSONParser.parse(Data(SettingsSchema.json.utf8)).value
        let taps = try #require(schema["$defs.tap.enum"])
        #expect(taps == .array(ActivationGestureTap.allCases.flatMap { tap in
            ActivationGestureModifier.allCases.map {
                .string(ActivationShortcut.tap(ModifierActivationGesture(modifier: $0, tap: tap)).text)
            }
        }))
        guard case .string(let pattern) = schema["$defs.keyShortcut.pattern"] else {
            Issue.record("The schema has no pattern for a shortcut")
            return
        }
        let modifiers = KeyModifier.allCases.map(\.rawValue)
        let differences = (0..<16).flatMap { bits in
            let held = modifiers.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element)
            return (KeyNames.all + ["Escape", "F21", "a", ""]).map { (held + [$0]).joined(separator: "+") }
        }.filter { text in
            let isInSchema = text.range(of: pattern, options: .regularExpression) != nil
            return isInSchema != [nil, "macOS uses this shortcut."].contains(refusal(text))
        }
        #expect(differences == [])
    }

    /// The documents mark these examples as `jsonc`, JSON with comments. No other page has one.
    @Test("Arpino accepts every example of a settings file in the documents", arguments: [
        "docs/configuration.md", "docs/keyboards.md",
    ])
    func examples(page: String) throws {
        let text = try String(contentsOf: RepositoryFiles.root.appending(path: page), encoding: .utf8)
        let examples = text.matches(of: /```jsonc\n([\s\S]*?)```/).map { String($0.1) }
        #expect(!examples.isEmpty)
        for example in examples {
            #expect(SettingsDocument.problems(in: example).map(\.description) == [], "\(example)")
        }
    }

    @Test("The tables of the document have every setting with its default, and every color")
    func tablesOfTheDocument() throws {
        let page = try String(
            contentsOf: RepositoryFiles.root.appending(path: "docs/configuration.md"), encoding: .utf8)
        let rows = page.matches(of: /\n\| `([a-zA-Z0-9.]+)` \| (.*?) \|/)
            .map { (name: String($0.1), next: String($0.2)) }
        // The drag key can be `null`, so the table has its two parts.
        let places = SettingsRules.places.filter { $0 != "schemaVersion" }.flatMap { place -> [SettingsPlace] in
            place == "drag" ? ["drag.key", "drag.gesture"] : [place]
        }
        #expect(rows.filter { $0.name.contains(".") }.map { "\($0.name) \($0.next)" }
            == places.map { "\($0) `\(SettingsRules.defaults[$0]?.line ?? "")`" })
        // The table has the words of the JSON Schema.
        #expect(rows.filter { !$0.name.contains(".") }.map {
            "\($0.name): \($0.next.replacing("`", with: ""))\($0.next.hasSuffix(".") ? "" : ".")"
        } == OverlayColor.allCases.map { "\($0.rawValue): \($0.description)" })
    }
}
