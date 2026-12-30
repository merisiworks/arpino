import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// The settings of a person with a real file and a real watch.
@MainActor
private final class Person {
    let folder: SettingsFolder
    let store: SettingsStore
    /// How often the app was told of a change.
    private(set) var news = 0
    /// Why a step was not possible any more.
    private(set) var refusedSteps: [SettingsProblems] = []
    /// What has become of each change that is in the file.
    private(set) var saved: [SettingsStore.Saved] = []

    /// Arpino has read the file. Without a text, there is none.
    init(_ text: String? = nil, pauseWithoutWatch: TimeInterval = 60,
         prepare: (SettingsFolder) throws -> Void = { _ in }) async throws {
        folder = try SettingsFolder()
        if let text { try folder.write(text) }
        try prepare(folder)
        store = SettingsStore(file: folder.file, pauseWithoutWatch: pauseWithoutWatch)
        // The watch can still report the deleted folder when the test is over.
        store.onChange = { [weak self] in self?.news += 1 }
        await reload()
    }

    func reload() async { await withCheckedContinuation { read in store.reload { read.resume() } } }

    var step: Int { store.settings.runtime.nudge.step }

    @discardableResult
    func change(_ values: [SettingsPlace: JSONValue], name: String = "Change") throws -> Bool {
        try change(.values(values), name: name)
    }

    @discardableResult
    func `import`(_ text: String) throws -> Bool {
        try change(.file(SettingsDocument(text)), name: "Import Settings")
    }

    private func change(_ change: SettingsChange, name: String) throws -> Bool {
        try store.change(change, name: name) { [weak self] in self?.saved.append($0) }
    }

    /// The text of the copy that the first import has made.
    var copy: String? { folder.text(of: folder.path + ".before-import") }

    func undo() { step(store.undo) }
    func redo() { step(store.redo) }

    private func step(_ step: () throws(SettingsProblems) -> Void) {
        do throws(SettingsProblems) { try step() } catch { refusedSteps.append(error) }
    }

    /// Waits until everything is in the file, and the store has its answer. Gives what the store says at a Quit.
    @discardableResult
    func waitForTheFile() async -> SettingsFileProblem? {
        await withCheckedContinuation { written in store.finishWriting { written.resume(returning: $0) } }
    }

    /// Imports this text. Before Arpino can write, the two folders or links change places.
    func importAndExchange(_ text: String, _ first: String, _ second: String) async throws {
        let letGo = try folder.holdWrites()
        try `import`(text)
        try await Task.sleep(for: .milliseconds(30))
        folder.exchange(first, second)
        letGo()
        await waitForTheFile()
    }

    /// Another program saves the file after Arpino has read it, and before Arpino can write.
    func meanwhile(_ text: String, _ steps: () throws -> Void) async throws {
        let letGo = try folder.holdWrites()
        try steps()
        // Without this pause, the other program can be first. Then the result must be the same.
        try await Task.sleep(for: .milliseconds(30))
        try folder.write(text)
        letGo()
        await waitForTheFile()
    }
}

private extension SettingsFileProblem {
    var isAboutTheChange: Bool { if case .changeDoesNotFit = self { true } else { false } }
}

private let withComment = """
    {
      // My settings.
      "nudge": { "step": 2 }, // two points
    }
    """

@MainActor
@Suite("The settings in use and in the file")
struct SettingsStoreTests {
    // MARK: Changes of the person

    @Test("A change counts at once. Then it is in the file, and all other text stays")
    func changeCountsAtOnce() async throws {
        let person = try await Person(withComment)
        #expect(person.step == 2 && person.store.isKnown && person.store.canChange && person.store.problem == nil)
        let news = person.news
        try person.change(["nudge.step": 3])
        #expect(person.step == 3 && person.news == news + 1)
        await person.waitForTheFile()
        #expect(person.folder.text() == withComment.replacing("\"step\": 2", with: "\"step\": 3"))
        #expect(person.step == 3 && person.news == news + 1, "The answer of the disk is no news")
    }

    @Test("Without a file the defaults count, and the first change makes the file")
    func firstChange() async throws {
        let person = try await Person()
        #expect(person.store.settings == .defaults && person.store.isKnown && person.store.canChange)
        #expect(try person.folder.contents.isEmpty)
        try person.change(["loupe.enabled": true])
        await person.waitForTheFile()
        let written = try SettingsDocument(#require(person.folder.text()))
        #expect(written.settings.loupe.isOn && written == person.store.document)
        #expect(written.text.contains("$schema"))
    }

    @Test("Of many quick changes none is lost, and the settings never go back in between")
    func manyQuickChanges() async throws {
        let person = try await Person(withComment)
        for step in 3...40 {
            try person.change(["nudge.step": JSONValue(integerLiteral: step)])
            #expect(person.step == step)
            if step.isMultiple(of: 7) { await Task.yield() }
            #expect(person.step == step)
        }
        try person.change(["freeMode.speed": 900])
        await person.waitForTheFile()
        let written = try SettingsDocument(#require(person.folder.text())).settings.runtime
        #expect(written.nudge.step == 40 && written.freeMode.pointerSpeed == 900)
        #expect(person.store.settings.runtime == written)
    }

    @Test("A change that breaks a rule changes nothing, and says why")
    func refusedChange() async throws {
        let person = try await Person(withComment)
        let news = person.news
        let problems = try #require(throws: SettingsProblems.self) { try person.change(["nudge.step": 0]) }
        #expect(problems.first.place == "nudge.step")
        await person.waitForTheFile()
        #expect(person.step == 2 && person.news == news && person.folder.text() == withComment)
        #expect(person.store.undoName == nil && person.saved.isEmpty)
    }

    // MARK: Undo

    @Test("Undo and Redo give back the exact text, one change after the other, with their names")
    func undoAndRedo() async throws {
        let person = try await Person(withComment)
        try person.change(["nudge.step": 3], name: "Change Step")
        try person.change(["controls.guided": false], name: "Turn Off Guided")
        await person.waitForTheFile()
        let last = person.folder.text()
        #expect(person.store.undoName == "Turn Off Guided" && person.store.redoName == nil)
        #expect(person.saved.map(\.isNextUndo) == [false, true])

        person.undo()
        #expect(person.store.settings.runtime.isGuided && person.step == 3)
        #expect(person.store.undoName == "Change Step" && person.store.redoName == "Turn Off Guided")
        person.undo()
        await person.waitForTheFile()
        #expect(person.folder.text() == withComment && person.step == 2 && person.store.undoName == nil)
        person.redo()
        person.redo()
        await person.waitForTheFile()
        #expect(person.folder.text() == last && !person.store.settings.runtime.isGuided)
        #expect(person.store.undoName == "Turn Off Guided" && person.store.redoName == nil)

        // A new change ends what Redo could make again.
        person.undo()
        try person.change(["nudge.step": 9], name: "Change Step")
        #expect(person.store.redoName == nil)
        await person.waitForTheFile()
        person.undo()
        await person.waitForTheFile()
        #expect(person.step == 3 && person.store.settings.runtime.isGuided && person.refusedSteps.isEmpty)
    }

    @Test("An Undo and a Redo that come before the change is in the file count too")
    func quickUndo() async throws {
        let person = try await Person(withComment)
        try person.change(["nudge.step": 3])
        person.undo()
        #expect(person.step == 2 && person.store.undoName == nil && person.store.redoName == "Change")
        await person.waitForTheFile()
        #expect(person.folder.text() == withComment && person.store.redoName == "Change")
        person.redo()
        person.undo()
        person.redo()
        await person.waitForTheFile()
        #expect(person.folder.text() == withComment.replacing("\"step\": 2", with: "\"step\": 3"))
        #expect(person.step == 3 && person.store.undoName == "Change" && person.store.redoName == nil)
    }

    @Test("After a change in an editor, Undo takes back only its own setting")
    func undoAfterAChangeInAnEditor() async throws {
        let person = try await Person(withComment)
        try person.change(["nudge.step": 3])
        await person.waitForTheFile()
        try person.folder.replace(with: #"{ "nudge": { "step": 3 }, "freeMode": { "speed": 900 } }"#)
        #expect(await eventually { person.store.settings.runtime.freeMode.pointerSpeed == 900 })
        person.undo()
        await person.waitForTheFile()
        #expect(person.folder.text() == #"{ "nudge": { "step": 2 }, "freeMode": { "speed": 900 } }"#)
    }

    @Test("An Undo that the file does not allow any more changes nothing, and says why")
    func refusedUndo() async throws {
        let person = try await Person("{}")
        try person.change(["actions.click": "O"])
        await person.waitForTheFile()
        let edited = #"{ "actions": { "click": "O", "doubleClick": "Space" } }"#
        try person.folder.replace(with: edited)
        #expect(await eventually { person.store.settings.runtime.actionKeys[.doubleClick] == "Space" })
        person.undo()
        await person.waitForTheFile()
        #expect(person.refusedSteps.count == 1 && person.folder.text() == edited)
        #expect(person.store.settings.runtime.actionKeys[.click] == "O")
        #expect(person.store.undoName == nil && person.store.redoName == nil, "It is not possible any more")
    }

    @Test("While the file is read-only there is no Undo and no Redo. After that, both are there again")
    func undoOfALockedFile() async throws {
        let person = try await Person(withComment)
        try person.change(["nudge.step": 3], name: "Change Step")
        try person.change(["freeMode.speed": 900], name: "Change Speed")
        person.undo()
        await person.waitForTheFile()
        let text = person.folder.text()
        #expect(chmod(person.folder.path, 0o400) == 0)
        await person.reload()
        #expect(person.store.undoName == nil && person.store.redoName == nil)
        person.undo()
        person.redo()
        await person.waitForTheFile()
        #expect(person.folder.text() == text && person.store.refusal == nil)

        #expect(chmod(person.folder.path, 0o600) == 0)
        await person.reload()
        #expect(person.store.undoName == "Change Step" && person.store.redoName == "Change Speed")
    }

    @Test("A change that the file refuses is no new step, so Redo stays as it was", arguments: [
        // What the person does while the editor saves. The editor changes the pointer speed.
        "a change", "a change and its Undo", "two changes", "a change that fits, and one that does not",
    ])
    func redoAfterARefusal(what: String) async throws {
        let person = try await Person(withComment)
        try person.change(["nudge.step": 3], name: "Change Step")
        try person.change(["loupe.enabled": true], name: "Change Loupe")
        person.undo()
        person.undo()
        await person.waitForTheFile()
        #expect(person.store.redoName == "Change Step" && person.store.undoName == nil)

        let edited = withComment.replacing("points\n", with: "points\n  \"freeMode\": { \"speed\": 700 }\n")
        try await person.meanwhile(edited) {
            if what == "a change that fits, and one that does not" {
                try person.change(["nudge.wasd": true], name: "Change Letter Keys")
            }
            try person.change(["freeMode.speed": 900], name: "Change Speed")
            #expect(person.store.redoName == nil)
            if what == "a change and its Undo" { person.undo() }
            if what == "two changes" { try person.change(["freeMode.speed": 1_000], name: "Change Speed Again") }
        }
        #expect(person.store.settings.runtime.freeMode.pointerSpeed == 700 && person.store.refusal != nil)
        if what == "a change that fits, and one that does not" {
            #expect(person.store.redoName == nil && person.store.undoName == "Change Letter Keys")
            return
        }
        #expect(person.store.redoName == "Change Step" && person.store.undoName == nil)
        person.redo()
        person.redo()
        await person.waitForTheFile()
        #expect(person.step == 3 && person.store.settings.loupe.isOn && person.refusedSteps.isEmpty)
        #expect(person.store.undoName == "Change Loupe" && person.store.redoName == nil)
    }

    @Test("An undone step can be made again after the next one was refused")
    func redoOfTheStepBefore() async throws {
        let person = try await Person(withComment)
        let edited = withComment.replacing("points\n", with: "points\n  \"freeMode\": { \"speed\": 700 }\n")
        try await person.meanwhile(edited) {
            try person.change(["nudge.step": 3], name: "Change Step")
            person.undo()
            try person.change(["freeMode.speed": 900], name: "Change Speed")
        }
        #expect(person.step == 2 && person.store.undoName == nil && person.store.redoName == "Change Step")
    }

    // MARK: Another program at the same moment

    struct Meeting: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let file: String
        let editor: String
        let change: [SettingsPlace: JSONValue]
        let result: String
        let afterUndo: String
    }

    @Test("A change here and one in an editor at the same moment are both in the file. Undo takes back only this one",
          arguments: [
        Meeting(testDescription: "two settings",
                file: withComment, editor: withComment.replacing("My settings", with: "Edited"),
                change: ["nudge.step": 7],
                result: withComment.replacing("My settings", with: "Edited").replacing("2 }", with: "7 }"),
                afterUndo: withComment.replacing("My settings", with: "Edited")),
        Meeting(testDescription: "two grid keys",
                file: #"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T Y"] } }"#,
                editor: #"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T 2"] } }"#,
                change: ["grid.keys": ["1 S D F", "G H J K", "L Semicolon Q W", "E R T Y"]],
                result: #"{ "grid": { "keys": ["1 S D F", "G H J K", "L Semicolon Q W", "E R T 2"] } }"#,
                afterUndo: #"{ "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T 2"] } }"#),
        Meeting(testDescription: "the drag key and its gesture",
                file: #"{ "drag": { "key": "U", "gesture": "toggle" } }"#,
                editor: #"{ "drag": { "key": "I", "gesture": "toggle" } }"#,
                change: ["drag": ["key": "U", "gesture": "hold"]],
                result: #"{ "drag": { "key": "I", "gesture": "hold" } }"#,
                afterUndo: #"{ "drag": { "key": "I", "gesture": "toggle" } }"#),
    ])
    func bothAtOnce(_ meeting: Meeting) async throws {
        let person = try await Person(meeting.file)
        try await person.meanwhile(meeting.editor) { try person.change(meeting.change) }
        #expect(person.folder.text() == meeting.result && person.store.document.text == meeting.result)
        #expect(person.store.problem == nil && person.saved.count == 1)
        person.undo()
        await person.waitForTheFile()
        #expect(person.folder.text() == meeting.afterUndo && person.store.document.text == meeting.afterUndo)
    }

    @Test("If an editor has just given the same setting another value, that one stays, and the person hears of it")
    func sameSettingAtOnce() async throws {
        let person = try await Person(withComment)
        let edited = withComment.replacing("\"step\": 2", with: "\"step\": 6")
        try await person.meanwhile(edited) { try person.change(["nudge.step": 3]) }
        #expect(person.folder.text() == edited && person.step == 6 && person.saved.isEmpty)
        #expect(person.store.problem?.isAboutTheChange == true)
        #expect(person.store.undoName == nil && person.store.redoName == nil)
    }

    @Test("If an editor has just made the same change, there is nothing that Undo could take back")
    func sameChangeAtOnce() async throws {
        let person = try await Person(withComment)
        let edited = withComment.replacing("\"step\": 2", with: "\"step\": 3")
        try await person.meanwhile(edited) { try person.change(["nudge.step": 3]) }
        #expect(person.folder.text() == edited && person.step == 3 && person.store.problem == nil)
        #expect(person.store.undoName == nil && person.saved.map(\.isNextUndo) == [false])
    }

    @Test("If an editor has just made a part of the same change, Undo takes back only the other part")
    func partOfTheChangeAtOnce() async throws {
        let person = try await Person(withComment)
        let edited = withComment.replacing("\"step\": 2", with: "\"step\": 3")
        try await person.meanwhile(edited) { try person.change(["nudge.step": 3, "freeMode.speed": 900]) }
        let both = try #require(person.folder.text())
        #expect(person.step == 3 && person.store.settings.runtime.freeMode.pointerSpeed == 900)
        // That is a matter of the editor alone.
        try person.folder.write(both.replacing("\"step\": 3", with: "\"step\": 8"))
        #expect(await eventually { person.step == 8 })
        person.undo()
        await person.waitForTheFile()
        #expect(person.step == 8 && person.store.settings.runtime.freeMode.pointerSpeed == 600)
        #expect(person.refusedSteps.isEmpty && person.store.problem == nil)
    }

    @Test("If an editor changes the setting right before an Undo, its value stays, and there is no Redo")
    func undoAtOnce() async throws {
        let person = try await Person(withComment)
        try person.change(["nudge.step": 3])
        await person.waitForTheFile()
        let edited = withComment.replacing("\"step\": 2", with: "\"step\": 6")
        try await person.meanwhile(edited) { person.undo() }
        #expect(person.folder.text() == edited && person.step == 6)
        #expect(person.store.problem?.isAboutTheChange == true)
        #expect(person.store.undoName == nil && person.store.redoName == nil)
    }

    @Test("An editor can empty the file before it writes. The change of the person waits for the whole file")
    func halfWrittenFile() async throws {
        let person = try await Person(withComment)
        let edited = withComment.replacing("My settings", with: "Edited")
        let letGo = try person.folder.holdWrites()
        try person.change(["nudge.step": 7])
        try await Task.sleep(for: .milliseconds(30))
        try person.folder.write("")
        letGo()
        // By then, Arpino has read the empty file two times.
        try await Task.sleep(for: .milliseconds(80))
        try person.folder.write(edited)
        #expect(await person.waitForTheFile() == nil)
        #expect(person.folder.text() == edited.replacing("2 }", with: "7 }") && person.step == 7)
        #expect(person.saved.count == 1 && person.store.problem == nil)
    }

    /// A program that may write in the folder could put another file in its place all the same.
    @Test("A file that has just become read-only is not replaced")
    func fileThatIsReadOnlyNow() async throws {
        let person = try await Person(withComment)
        #expect(chmod(person.folder.path, 0o400) == 0)
        try person.change(["nudge.step": 3])
        #expect(await person.waitForTheFile() == .readOnly)
        #expect(person.folder.text() == withComment && person.folder.mode() == 0o400 && person.step == 2)
    }

    @Test("A change of a value that the person has not seen changes nothing, and the person hears why at once")
    func valueThatNobodyHasSeen() async throws {
        let person = try await Person(withComment), news = person.news
        #expect(try !person.store.change(.values(["nudge.step": 3], seen: ["nudge.step": 4]), name: "Change Step"))
        #expect(person.step == 2 && person.news == news + 1 && person.store.undoName == nil)
        #expect(person.store.refusal?.isAboutTheChange == true && person.store.canChange)
        #expect(await person.waitForTheFile()?.isAboutTheChange == true && person.folder.text() == withComment)
    }

    @Test("If the file refuses several changes, the person hears of each of them, and of each setting once")
    func severalRefusals() async throws {
        let person = try await Person(withComment)
        let edited = "{ \"nudge\": { \"step\": 5 },\n  \"freeMode\": { \"speed\": 900 } }"
        try await person.meanwhile(edited) {
            for step: JSONValue in [3, 4] { try person.change(["nudge.step": step]) }
            try person.change(["freeMode.speed": 700])
            try person.change(["loupe.enabled": true])
        }
        #expect(person.store.refusal?.sentence == "The settings file has changed, and your changes don't fit it any "
            + "more. Line 1, nudge.step: This setting has another value now. "
            + "Line 2, freeMode.speed: This setting has another value now.")
        #expect(person.step == 5 && person.store.settings.loupe.isOn)
        #expect(person.store.settings.runtime.freeMode.pointerSpeed == 900)
        // After the person has read them, only the next one counts.
        person.store.forgetRefusal()
        try person.store.change(.values(["nudge.step": 3], seen: ["nudge.step": 4]), name: "Change Step")
        #expect(person.store.refusal?.sentence.hasPrefix("The settings file has changed, and your change doesn't fit ")
            == true)
    }

    @Test("A refused import does not hide that another change was refused too, in either order",
          arguments: [true, false])
    func refusedImportAndChange(importIsFirst: Bool) async throws {
        let person = try await Person("{}"), edited = #"{ "freeMode": { "speed": 800 } }"#
        try await person.meanwhile(edited) {
            if importIsFirst { try person.import(withComment) }
            try person.change(["freeMode.speed": 900])
            if !importIsFirst { try person.import(withComment) }
        }
        #expect(person.store.refusal?.sentence == "The settings file has changed, and your change doesn't fit it any "
            + "more. Line 1, freeMode.speed: This setting has another value now. Nothing was imported either. "
            + "Import again to see the difference.")
        #expect(person.folder.text() == edited && person.step == 1 && person.store.undoName == nil)
    }

    @Test("If nothing can be saved any more, the person reads that, in place of the reason for an earlier change")
    func failedWriteAfterARefusal() async throws {
        let person = try await Person(withComment), config = person.folder.home + "/.config/arpino"
        try person.store.change(.values(["nudge.step": 3], seen: ["nudge.step": 4]), name: "Change Step")
        #expect(person.store.refusal?.isAboutTheChange == true)
        #expect(chmod(config, 0o500) == 0)
        try person.change(["loupe.enabled": true])
        #expect(await person.waitForTheFile() == .folderIsReadOnly(config))
        #expect(person.folder.text() == withComment)
    }

    @Test("A change that comes after a failed one does not blame the editor")
    func refusalAfterAFailedWrite() async throws {
        let person = try await Person(withComment)
        let config = person.folder.home + "/.config/arpino", letGo = try person.folder.holdWrites()
        try person.change(["nudge.step": 3])
        try person.change(["nudge.step": 4])
        try await Task.sleep(for: .milliseconds(30))
        #expect(chmod(config, 0o500) == 0)
        letGo()
        #expect(await person.waitForTheFile() == .system(EACCES))
        #expect(person.step == 2 && person.store.undoName == nil && person.store.lock == .folderIsReadOnly(config))
    }

    // MARK: Changes in an editor

    @Test("A change in an editor counts as soon as the file is saved, and makes one piece of news")
    func changeInAnEditor() async throws {
        let person = try await Person(withComment)
        let news = person.news
        try person.folder.write(#"{ "nudge": { "step": 5 } }"#)
        #expect(await eventually { person.step == 5 })
        #expect(person.news == news + 1 && person.store.undoName == nil)
        try FileManager.default.removeItem(atPath: person.folder.path)
        #expect(await eventually { person.store.settings == .defaults })
        #expect(person.store.canChange && person.store.problem == nil)
    }

    @Test("An error in the file changes nothing: the last settings stay in use until the file is right again")
    func errorInAnEditor() async throws {
        let person = try await Person(withComment)
        try person.folder.write(#"{ "nudge": { "step": 5, } "#)
        #expect(await eventually { person.store.problem != nil })
        guard case .invalid = person.store.problem else { return #expect(Bool(false), "\(person.store.problem!)") }
        #expect(person.step == 2 && person.store.isKnown && !person.store.canChange && person.store.canImport)

        // The controls are off then. A change that comes too late does nothing, and the person hears of it.
        #expect(try !person.change(["nudge.step": 9]))
        #expect(person.step == 2 && person.store.undoName == nil)
        #expect(await person.waitForTheFile() == person.store.fileProblem)
        try person.folder.write("")
        #expect(await eventually { person.store.problem?.sentence.contains("The file is empty") == true })
        #expect(person.store.refusal == person.store.fileProblem, "The reason of today counts")

        try person.folder.write(#"{ "nudge": { "step": 5 } }"#)
        #expect(await eventually { person.step == 5 })
        #expect(person.store.problem == .changeIsLost && person.store.canChange)
        person.store.forgetRefusal()
        #expect(person.store.problem == nil)
    }

    /// The folder of the file is a link to the folder "2". The folder "6" has another file. Their names are the steps.
    private func linkFolder(in folder: SettingsFolder) throws {
        for step in [2, 6] {
            try folder.write("{ \"nudge\": { \"step\": \(step) } }", to: "\(folder.home)/\(step)/config.json")
        }
        try folder.link(folder.home + "/.config/arpino", to: "../2")
    }

    @Test("Another folder can take the place of the old one. Arpino then hears of the changes in the new one")
    func exchangedFolder() async throws {
        let person = try await Person { folder in
            try linkFolder(in: folder)
            try folder.link(folder.home + "/prepared/arpino", to: "../2")
        }
        let home = person.folder.home
        #expect(person.step == 2)
        person.folder.exchange(home + "/.config", home + "/prepared")
        // The watch hears of the exchange, and Arpino watches the new folder then.
        try await Task.sleep(for: .milliseconds(300))
        try person.folder.link(home + "/.config/new", to: "../6")
        #expect(rename(home + "/.config/new", home + "/.config/arpino") == 0)
        #expect(await eventually { person.step == 6 })
    }

    @Test("If macOS cannot watch a folder on the way, Arpino looks at the file again and again")
    func withoutAWatch() async throws {
        let person = try await Person(pauseWithoutWatch: 0.05) { folder in
            try linkFolder(in: folder)
            // A person can go through this folder, but not look into it.
            #expect(chmod(folder.home + "/.config", 0o300) == 0)
        }
        #expect(person.step == 2)
        // For a moment, macOS can still report what has happened right before the watch began.
        try await Task.sleep(for: .milliseconds(300))
        let link = person.folder.home + "/.config/arpino"
        try person.folder.link(link + ".new", to: "../6")
        #expect(rename(link + ".new", link) == 0)
        #expect(await eventually { person.step == 6 })
        let news = person.news
        try await Task.sleep(for: .milliseconds(200))
        #expect(person.news == news, "Nothing has changed since then")
    }

    @Test("With an error in the file at the start, the defaults work, and Arpino knows that they are not the person's")
    func errorAtTheStart() async throws {
        let person = try await Person("{ nudge: 1 }")
        #expect(person.store.settings == .defaults && !person.store.isKnown && !person.store.canChange)
        try person.folder.write(withComment)
        #expect(await eventually { person.store.isKnown })
        #expect(person.step == 2 && person.store.problem == nil)
    }

    @Test("The answer of an earlier read does not take back a change that is on its way")
    func readingBeforeAChange() async throws {
        let person = try await Person(withComment)
        let letGo = try person.folder.holdWrites()
        await withCheckedContinuation { read in
            person.store.reload { read.resume() }
            #expect(throws: Never.self) { try person.change(["nudge.step": 3]) }
        }
        #expect(person.step == 3)
        letGo()
        await person.waitForTheFile()
        #expect(person.step == 3 && person.folder.text()?.contains("\"step\": 3") == true)
    }

    // MARK: The disk

    @Test("If a change cannot be saved, the settings are again what the file says, and the person hears of it")
    func failedWrite() async throws {
        let person = try await Person(withComment), folder = person.folder.home + "/.config/arpino"
        #expect(chmod(folder, 0o500) == 0)
        try person.change(["nudge.step": 3])
        #expect(person.step == 3)
        await person.waitForTheFile()
        #expect(person.step == 2 && person.store.problem == .folderIsReadOnly(folder) && !person.store.canChange)
        #expect(person.store.lock == person.store.problem)
        #expect(!person.store.canImport && person.store.undoName == nil)

        // The folder is right again before the person has looked.
        #expect(chmod(folder, 0o700) == 0)
        await person.reload()
        #expect(person.store.problem == .changeIsLost && person.store.lock == nil && person.store.canChange)
        #expect(await person.waitForTheFile() == .changeIsLost && person.store.undoName == nil)
    }

    @Test("A Quit hears that a change is not in the file, also later, until the person knows it")
    func finishWriting() async throws {
        let person = try await Person(withComment), folder = person.folder.home + "/.config/arpino"
        #expect(await person.waitForTheFile() == nil, "nothing is on its way")
        try person.change(["nudge.step": 3])
        #expect(await person.waitForTheFile() == nil && person.saved.count == 1)

        #expect(chmod(folder, 0o500) == 0)
        try person.change(["nudge.step": 4])
        let reason = SettingsFileProblem.folderIsReadOnly(folder)
        #expect(await person.waitForTheFile() == reason && person.saved.count == 1)
        #expect(await person.waitForTheFile() == reason, "nothing is on its way now")
        person.store.forgetRefusal()
        #expect(await person.waitForTheFile() == nil)
        #expect(chmod(folder, 0o700) == 0)
        await person.reload()
        #expect(person.store.problem == nil, "The person knows it already")
    }

    @Test("A change can be too late for a file that was edited in the meantime. The next change does not hide that")
    func changeThatDoesNotFit() async throws {
        let person = try await Person("{}")
        let edited = #"{ "actions": { "doubleClick": "O" } }"#
        try person.folder.write(edited)
        try person.change(["actions.click": "O"], name: "Change Click Key")
        await person.waitForTheFile()
        #expect(person.store.problem?.isAboutTheChange == true && person.store.fileProblem == nil)
        #expect(person.folder.text() == edited && person.store.canChange)
        #expect(person.store.settings.runtime.actionKeys[.doubleClick] == "O")
        #expect(person.saved.isEmpty && person.store.undoName == nil)

        try person.change(["nudge.step": 3])
        await person.waitForTheFile()
        await person.reload()
        #expect(person.step == 3 && person.store.problem?.isAboutTheChange == true)
        person.store.forgetRefusal()
        #expect(person.store.problem == nil && person.store.undoName == "Change")
    }

    @Test("Of two changes on their way, Undo takes back only the one that has reached the file")
    func undoBehindARefusal() async throws {
        let person = try await Person("{}")
        try person.folder.write(#"{ "actions": { "doubleClick": "O" } }"#)
        try person.change(["actions.click": "O"], name: "Change Click Key")
        try person.change(["nudge.step": 3], name: "Change Nudge Step")
        await person.waitForTheFile()
        #expect(person.step == 3 && person.store.problem?.isAboutTheChange == true)
        #expect(person.store.undoName == "Change Nudge Step")
        person.undo()
        #expect(person.step == 1 && person.store.undoName == nil)
        await person.waitForTheFile()
        #expect(person.store.settings.runtime.actionKeys[.doubleClick] == "O" && person.refusedSteps.isEmpty)
    }

    // MARK: Import

    @Test("An import takes the place of a file with an error, and Arpino keeps a copy of that file")
    func importOverAnError() async throws {
        let broken = "{ // half done\n"
        let person = try await Person(broken)
        #expect(person.store.canImport && !person.store.canChange)
        try person.import(withComment)
        #expect(person.step == 2)
        await person.waitForTheFile()
        #expect(person.folder.text() == withComment && person.copy == broken)
        #expect(person.saved == [.init(copy: "config.json.before-import", isNextUndo: true)])
        #expect(person.store.isKnown && person.store.canChange && person.store.problem == nil)
    }

    @Test("A file with an error that is also read-only cannot be replaced, so nothing is written next to it")
    func importOverALockedFile() async throws {
        let person = try await Person("{ // half done\n")
        #expect(chmod(person.folder.path, 0o400) == 0)
        await person.reload()
        #expect(!person.store.canImport && person.store.lock == .readOnly)
        guard case .invalid = person.store.problem else { return #expect(Bool(false), "The error is still there") }
        #expect(try !person.import(withComment))
        await person.waitForTheFile()
        #expect(try person.folder.contents == [".config", ".config/arpino", ".config/arpino/config.json"])
        #expect(person.store.refusal == person.store.fileProblem)
    }

    @Test("If another program saves the file during an import, nothing is replaced, and there is no copy")
    func changeDuringAnImport() async throws {
        let person = try await Person("{ // half done\n")
        try await person.meanwhile("{ // more\n") { try person.import(withComment) }
        #expect(await person.waitForTheFile() == .changedBeforeImport)
        #expect(person.folder.text() == "{ // more\n" && person.saved.isEmpty)
        #expect(try person.folder.contents.allSatisfy { !$0.contains("before-import") })
    }

    /// The folder of the settings is a link to one of two profiles, and each of them has a copy of its own.
    @Test("If the folder of the settings becomes another one during an import, only a file with the same text changes",
          arguments: [true, false])
    func importDuringAChangeOfProfiles(hasSameText: Bool) async throws {
        let person = try await Person(), folder = person.folder
        let other = hasSameText ? withComment : #"{ "nudge": { "step": 6 } }"#
        for (profile, text) in [("/a", withComment), ("/b", other)] {
            try folder.write(text, to: folder.home + profile + "/config.json")
        }
        try folder.write("{ // of b\n", to: folder.home + "/b/config.json.before-import")
        let link = folder.home + "/.config/arpino"
        try folder.link(link, to: folder.home + "/a")
        await person.reload()
        #expect(person.step == 2)

        try folder.link(link + ".new", to: folder.home + "/b")
        try await person.importAndExchange("{}", link, link + ".new")
        #expect(await person.waitForTheFile() == (hasSameText ? nil : .changedBeforeImport))
        #expect(folder.text(of: folder.home + "/a/config.json") == withComment)
        #expect(folder.text(of: folder.home + "/a/config.json.before-import") == nil)
        #expect(folder.text(of: folder.home + "/b/config.json.before-import") == "{ // of b\n")
        #expect(folder.text(of: folder.home + "/b/config.json") == (hasSameText ? "{}" : other))
        // Nobody can see a difference between two files with the same text. But then the copy is next to the right one.
        let copies = try folder.contents.filter { $0.hasPrefix("b/config.json.before-import-") }
        #expect(copies == (hasSameText ? ["b/config.json.before-import-2"] : []))
        #expect(person.saved.map(\.copy) == (hasSameText ? ["config.json.before-import-2"] : []))
    }

    /// No link shows that this is another folder now.
    @Test("If an equal folder takes the place of the one with the settings during an import, it gets a copy too")
    func importDuringAnExchangeOfFolders() async throws {
        let person = try await Person(withComment), folder = person.folder, other = folder.home + "/other"
        try folder.write(withComment, to: other + "/config.json")
        try folder.write("{ // another one\n", to: other + "/config.json.before-import")
        try await person.importAndExchange("{}", folder.home + "/.config/arpino", other)
        #expect(await person.waitForTheFile() == nil)
        #expect(folder.text() == "{}" && person.copy == "{ // another one\n")
        #expect(person.saved.map(\.copy) == ["config.json.before-import-2"])
        #expect(folder.text(of: folder.path + ".before-import-2") == withComment)
    }

    /// In both folders, the settings file is a link to the same file somewhere else.
    @Test("If there can be no copy next to the link that is there by then, the import changes nothing")
    func importWithoutAPlaceForTheCopy() async throws {
        let person = try await Person(), folder = person.folder
        let own = folder.home + "/.config/arpino", other = folder.home + "/.config/other"
        try folder.write(withComment, to: folder.home + "/dotfiles/arpino.json")
        for link in [folder.path, other + "/config.json"] {
            try folder.link(link, to: folder.home + "/dotfiles/arpino.json")
        }
        await person.reload()
        #expect(chmod(other, 0o500) == 0)
        try await person.importAndExchange("{}", own, other)
        #expect(await person.waitForTheFile() == .system(EACCES))
        #expect(folder.text() == withComment && person.step == 2 && person.saved.isEmpty)
    }

    /// The person has gone back to it with a link.
    @Test("An import over a copy of an earlier import keeps another copy of that one")
    func importOverACopy() async throws {
        let broken = "{ // half done\n", person = try await Person(broken), folder = person.folder
        try folder.replaceWithLink(to: "config.json.before-import", text: broken)
        await person.reload()
        try person.import(withComment)
        #expect(await person.waitForTheFile() == nil)
        #expect(person.saved == [.init(copy: "config.json.before-import-2", isNextUndo: true)])
        #expect(folder.text(of: folder.path + ".before-import-2") == broken)
        #expect(folder.text() == withComment && person.copy == withComment)
    }

    @Test("An import into a folder that has just become read-only changes nothing, and the reason names the folder")
    func importIntoAReadOnlyFolder() async throws {
        let person = try await Person(withComment), config = person.folder.home + "/.config/arpino"
        #expect(chmod(config, 0o500) == 0)
        try person.import("{}")
        #expect(await person.waitForTheFile() == .folderIsReadOnly(config))
        #expect(person.folder.text() == withComment && person.copy == nil && person.step == 2)
    }

    @Test("An import of the defaults makes the file, or replaces one with an error, although no setting changes",
          arguments: [nil, "{ // half done\n"])
    func importOfTheSettingsInUse(old: String?) async throws {
        let person = try await Person(old)
        try person.import(SettingsDocument.new.text)
        await person.waitForTheFile()
        #expect(person.folder.text() == SettingsDocument.new.text && person.store.canChange)
        #expect(person.saved.map(\.isNextUndo) == [false] && person.store.undoName == nil, "No setting has changed")
    }

    @Test("An import over a good file keeps a copy of it too, and Undo brings the old file back")
    func importOverAGoodFile() async throws {
        let person = try await Person(withComment)
        try person.import("{}")
        await person.waitForTheFile()
        #expect(person.folder.text() == "{}" && person.store.settings == .defaults && person.copy == withComment)
        #expect(person.saved == [.init(copy: "config.json.before-import", isNextUndo: true)])
        person.undo()
        await person.waitForTheFile()
        #expect(person.folder.text() == withComment && person.step == 2)
        // The second import over the same text needs no second copy.
        try person.import("{ }")
        await person.waitForTheFile()
        #expect(person.saved.last?.copy == "config.json.before-import")
        #expect(try person.folder.contents.filter { $0.contains("before-import") }.count == 1)
    }

    @Test("After an import that has changed only comments, Undo says why it is not possible any more")
    func undoOfOtherComments() async throws {
        let person = try await Person("{ } // mine\n")
        try person.import("{ } // yours\n")
        await person.waitForTheFile()
        try person.folder.write("{ \"loupe\": { \"enabled\": true } } // yours\n")
        #expect(await eventually { person.store.settings.loupe.isOn })
        #expect(person.store.undoName == "Import Settings")
        person.undo()
        #expect(person.refusedSteps.map(\.first.message)
            == ["The import has changed only the text of the file, and no setting."])
        #expect(person.store.undoName == nil && person.copy == "{ } // mine\n")
    }

    @Test("An import of the text that the file has already is no step")
    func importOfTheSameText() async throws {
        let person = try await Person(withComment)
        try person.change(["nudge.step": 3], name: "Change Step")
        await person.waitForTheFile()
        let text = try #require(person.folder.text())
        #expect(try person.store.isInFile(SettingsDocument(text)))
        #expect(try !person.store.isInFile(SettingsDocument(withComment)))
        try person.import(text)
        await person.waitForTheFile()
        #expect(person.saved.count == 1 && person.store.undoName == "Change Step")
    }

    @Test("An import replaces only the file that the person has seen", arguments: [withComment, "{ // half done\n"])
    func importOverAnotherFile(old: String) async throws {
        let person = try await Person(old)
        let edited = #"{ "nudge": { "step": 5 } }"#
        try person.folder.write(edited)
        try person.import("{}")
        await person.waitForTheFile()
        #expect(person.folder.text() == edited && person.step == 5 && person.saved.isEmpty)
        #expect(person.store.problem == .changedBeforeImport && person.store.fileProblem == nil)
        // The person looks at the difference and imports again.
        person.store.forgetRefusal()
        try person.import("{}")
        await person.waitForTheFile()
        #expect(person.folder.text() == "{}" && person.store.problem == nil)
    }

    @Test("An Undo after an import that the file has refused changes nothing, also if it comes before the refusal",
          arguments: [true, false])
    func undoOfARefusedImport(comesAtOnce: Bool) async throws {
        let person = try await Person(withComment)
        // The editor has the same value. Undo would find it there, and put back the old one.
        let edited = #"{ "nudge": { "step": 7 }, "loupe": { "enabled": true } }"#
        try await person.meanwhile(edited) {
            try person.import(#"{ "nudge": { "step": 7 } }"#)
            if comesAtOnce { person.undo() }
        }
        #expect(person.store.problem == .changedBeforeImport)
        #expect(person.store.undoName == nil && person.store.redoName == nil)
        person.undo()
        await person.waitForTheFile()
        #expect(person.folder.text() == edited && person.step == 7 && person.store.settings.loupe.isOn)
    }

    @Test("A linked file stays a link after a change")
    func linkedFile() async throws {
        let person = try await Person()
        let target = person.folder.home + "/dotfiles/arpino.json"
        try person.folder.write(withComment, to: target)
        try person.folder.link(person.folder.path, to: target)
        await person.reload()
        try person.change(["nudge.step": 3])
        await person.waitForTheFile()
        #expect(person.folder.text(of: target)?.contains("\"step\": 3") == true)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: person.folder.path) == target)
        // The store watches the place at the end of the link.
        try person.folder.write(withComment, to: target)
        #expect(await eventually { person.step == 2 })
    }
}
