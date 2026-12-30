import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@MainActor
@Suite("The Settings window")
struct SettingsWindowTests {
    // MARK: Texts and Undo

    @Test("While a person types, Undo belongs to the text field. After that, it takes back one setting after the other")
    func undoAndTextFields() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        #expect(person.title(of: .undo) == nil && person.title(of: .redo) == nil)
        try person.type("7", in: "nudge.step")
        #expect(person.title(of: .undo) == "Undo Typing" && person.settings.runtime.nudge.step == 1)
        person.choose(.undo)
        #expect(try person.text(in: "nudge.step") == "1" && person.title(of: .undo) == nil)
        #expect(person.title(of: .redo) == "Redo Typing")
        person.choose(.redo)
        #expect(try person.text(in: "nudge.step") == "7")
        try person.press(.keyReturn, "\r")
        #expect(person.settings.runtime.nudge.step == 7)
        // The cursor is still in the field, and the text is a setting.
        #expect(person.window.firstResponder is NSTextView && person.title(of: .undo) == "Undo Change Nudge Step")
        try person.use("W, A, S, D nudge too, while you hold a click key")
        #expect(person.title(of: .undo) == "Undo Change Nudge with Letter Keys")

        person.choose(.undo)
        #expect(!person.settings.runtime.nudge.lettersAreOn && person.settings.runtime.nudge.step == 7)
        person.choose(.undo)
        #expect(try person.text(in: "nudge.step") == "1" && person.settings == .defaults)
        #expect(person.title(of: .undo) == nil && person.title(of: .redo) == "Redo Change Nudge Step")
        // Typing goes on in the same field.
        try person.type("9", in: "nudge.step")
        person.choose(.undo)
        #expect(try person.text(in: "nudge.step") == "1" && person.title(of: .undo) == nil)
        try person.type("", in: "nudge.step")
        try person.press(.keyEscape, "\u{1b}")
        #expect(try person.text(in: "nudge.step") == "1")
        person.choose(.redo)
        person.choose(.redo)
        #expect(try person.text(in: "nudge.step") == "7" && person.settings.runtime.nudge.lettersAreOn)
        await person.waitForTheFile()
        let written = try #require(person.folder.text())
        #expect(try SettingsDocument(written).settings == person.settings)
    }

    enum WayOutOfAField: CaseIterable {
        case returnKey, otherField, otherControl, otherPane, otherApp, closing, quitting
    }

    @Test("A typed text counts however the person leaves the field, and this is one step",
          arguments: WayOutOfAField.allCases)
    func typedText(_ way: WayOutOfAField) async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("900", in: "freeMode.speed")
        #expect(person.settings == .defaults)
        switch way {
        case .returnKey: try person.press(.keyReturn, "\r")
        case .otherField: try person.putCursor(in: "nudge.step")
        case .otherControl: try person.use("W, A, S, D nudge too, while you hold a click key")
        case .otherPane: person.editor.pane = .general
        case .otherApp: person.leaveWindow()
        case .closing: person.window.close()
        case .quitting: person.controller.finish()
        }
        person.layOut()
        #expect(person.settings.runtime.freeMode.pointerSpeed == 900)
        if way == .otherControl { person.editor.undo() }
        #expect(person.editor.undoName == "Change Pointer Speed")
        person.editor.undo()
        #expect(person.settings == .defaults && person.editor.undoName == nil)
    }

    @Test("A number outside the limits stays in its field with a sentence, and the setting stays as it was")
    func numberOutsideTheLimits() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("0", in: "nudge.step")
        try person.press(.keyReturn, "\r")
        let sentence = "Must be a whole number from 1 to 100."
        #expect(person.settings == .defaults && person.shows(sentence) && person.announcements == [sentence])
        #expect(try person.text(in: "nudge.step") == "0")
        try person.type("half", in: "nudge.step")
        #expect(!person.shows(sentence))
        person.leaveWindow()
        #expect(person.shows("Enter a number, such as 1.") && person.settings == .defaults)

        // Another setting counts all the same.
        try person.use("W, A, S, D nudge too, while you hold a click key")
        #expect(person.settings.runtime.nudge.lettersAreOn && person.shows("Enter a number, such as 1."))
        // Undo first drops what is not saved.
        #expect(person.editor.undoName == "Change Nudge Step")
        person.editor.undo()
        #expect(try person.text(in: "nudge.step") == "1" && person.settings.runtime.nudge.lettersAreOn)
    }

    @Test("Undo drops one number after the other that is not saved, and the last one goes first. Escape drops all")
    func severalNumbersOutsideTheLimits() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        func typeWrongNumbers() throws {
            for place in ["freeMode.scrollLines", "nudge.step", "freeMode.easeInMilliseconds"] {
                try person.type("9999", in: place)
            }
            try person.press(.keyReturn, "\r")
        }
        try typeWrongNumbers()
        #expect(person.settings == .defaults && person.editor.typed.count == 3)
        for (place, title) in [
            ("freeMode.easeInMilliseconds", "Undo Change Time to Full Speed"), ("nudge.step", "Undo Change Nudge Step"),
            ("freeMode.scrollLines", "Undo Change Scroll Amount"),
        ] {
            #expect(person.title(of: .undo) == title)
            #expect(try person.text(in: place) == "9999")
            person.choose(.undo)
            #expect(try person.text(in: place) != "9999")
        }
        #expect(person.title(of: .undo) == nil && person.editor.typed.isEmpty)

        try typeWrongNumbers()
        try person.press(.keyEscape, "\u{1b}")
        #expect(person.editor.typed.isEmpty && person.controller.window != nil && person.settings == .defaults)
    }

    @Test("Escape drops a text that is not saved. The next Escape closes the window")
    func escape() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("7", in: "nudge.step")
        try person.press(.keyEscape, "\u{1b}")
        #expect(person.controller.window != nil && person.settings == .defaults)
        #expect(try person.text(in: "nudge.step") == "1")
        try person.press(.keyEscape, "\u{1b}")
        #expect(person.controller.window == nil && person.settings == .defaults)
    }

    @Test("Escape closes the window also from the list of panes, and without the focus on anything",
          arguments: [true, false])
    func escapeWithoutAField(listHasFocus: Bool) async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        let list = person.view(NSTableView.self)
        #expect(list != nil && person.window.makeFirstResponder(listHasFocus ? list : nil))
        try person.press(.keyEscape, "\u{1b}")
        #expect(person.controller.window == nil)
    }

    @Test("An Undo shows the pane and the look where it changes something, also after the window was closed")
    func undoShowsItsPlace() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("900", in: "freeMode.speed")
        person.editor.pane = .appearance
        person.editor.look = .highContrast
        try person.type("3", in: "appearance.highContrast.lineWidth")
        person.editor.look = .standard
        #expect(person.editor.undoName == "Change Line Thickness in High Contrast")
        person.editor.pane = .general
        try person.use("Move the pointer to the only control in the chosen square")
        person.window.close()
        person.openWindow()
        #expect(person.editor.pane == .general)

        person.choose(.undo)
        #expect(person.editor.pane == .general)
        person.choose(.undo)
        #expect(person.editor.pane == .appearance && person.editor.look == .highContrast)
        #expect(try person.text(in: "appearance.highContrast.lineWidth") == "2")
        person.choose(.undo)
        #expect(person.editor.pane == .behavior && person.settings == .defaults)
    }

    @Test("The window opens at its usual size. No pane makes it larger, and a person can make it only a little smaller")
    func size() async throws {
        let person = try await SettingsPerson("{}")
        for pane in SettingsPane.allCases {
            person.editor.pane = pane
            person.layOut()
            #expect(person.window.contentLayoutRect.size == CGSize(width: 900, height: 600), "\(pane)")
        }
        person.window.setContentSize(CGSize(width: 300, height: 300))
        person.layOut()
        #expect(person.window.contentLayoutRect.size == CGSize(width: 860, height: 540))
    }

    // MARK: The file

    @Test("An edit in another program shows in the open window at once")
    func editInAnotherProgram() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.folder.replace(with: #"{ "nudge": { "step": 5, "wasd": true } }"#)
        #expect(await eventually { person.settings.runtime.nudge.step == 5 })
        #expect(try person.text(in: "nudge.step") == "5")
        #expect(try person.control("W, A, S, D nudge too, while you hold a click key").isOn == true)
    }

    enum Entry: CaseIterable {
        case number, border, slider, pickedColor, typedColor, key, gridKey

        /// What another program writes while the person chooses.
        var newer: String {
            switch self {
            case .number: #"{ "nudge": { "step": 7 } }"#
            // The lines between the cells become thicker with the border.
            case .border: #"{ "appearance": { "cellLineWidth": 0.5 } }"#
            case .slider: #"{ "appearance": { "opacity": 0.9 } }"#
            case .pickedColor, .typedColor: ##"{ "appearance": { "colors": { "lines": "#BB9966" } } }"##
            case .key: #"{ "actions": { "click": "P" } }"#
            case .gridKey: #"{ "grid": { "keys": ["2 S D F", "G H J K", "L Semicolon Q W", "E R T Y"] } }"#
            }
        }

        /// The way a person ends it in the window.
        @MainActor
        func finish(by person: SettingsPerson) throws {
            switch self {
            case .number, .border, .typedColor: try person.press(.keyReturn, "\r")
            case .slider: person.editor.takeSlider()
            case .pickedColor: person.editor.takeColors()
            case .key, .gridKey: try person.press(.keyO, "o")
            }
        }

        @MainActor
        func begin(by person: SettingsPerson) throws {
            switch self {
            case .number: try person.type("5", in: "nudge.step")
            case .border: try person.type("3", in: "appearance.lineWidth")
            case .slider: person.editor.slide(to: ["appearance.opacity": 0.6], in: .opacity)
            case .pickedColor: try person.pick("#AA8855", for: "Structure color")
            case .typedColor: try person.type("#AA8855", in: "appearance.colors.border")
            case .key: try person.use("actions.click")
            case .gridKey: try person.use("grid.keys.0")
            }
        }

        /// The person chooses another value before the end.
        @MainActor
        func goOn(with person: SettingsPerson) throws {
            switch self {
            case .number, .border: try person.typeOn("5")
            case .slider: person.editor.slide(to: ["appearance.opacity": 0.7], in: .opacity)
            case .pickedColor: try person.pick("#AA8866", for: "Structure color")
            case .typedColor, .key, .gridKey: break
            }
        }

        var pane: SettingsPane {
            switch self {
            case .number: .behavior
            case .border, .slider, .pickedColor, .typedColor: .appearance
            case .key, .gridKey: .shortcuts
            }
        }
    }

    @Test("A value that another program has saved in the meantime stays, however the person finishes their own one",
          arguments: Entry.allCases.map { ($0, "in the window") } + [
              (.number, "in another app"), (.number, "closing"), (.number, "quitting"), (.slider, "quitting"),
              (.pickedColor, "quitting"), (.number, "after another try"), (.slider, "after another try"),
              (.pickedColor, "after another try"),
          ])
    func newerValue(entry: Entry, end: String) async throws {
        let person = try await SettingsPerson("{}", showing: entry.pane)
        person.editor.colorPause = .seconds(60)
        try entry.begin(by: person)
        try person.folder.write(entry.newer)
        let newer = try SettingsDocument(entry.newer).settings
        #expect(await eventually { person.settings == newer })
        person.layOut()
        switch end {
        case "in the window": try entry.finish(by: person)
        case "after another try":
            try entry.goOn(with: person)
            try entry.finish(by: person)
        case "in another app": person.leaveWindow()
        case "closing": person.window.close()
        default: person.controller.finish()
        }
        let refusal = await person.waitForTheFile()
        #expect(person.settings == newer && person.folder.text() == entry.newer && person.editor.undoName == nil)
        #expect(person.editor.typed.isEmpty && person.editor.slider == nil && person.editor.colors.isEmpty)
        let sentence = try #require(refusal).sentence
        #expect(sentence.hasPrefix("The settings file has changed, and your change doesn't fit it any more. ")
            && sentence.hasSuffix("has another value now."))
        if end == "closing" { person.openWindow() }
        #expect(person.shows(sentence))
    }

    @Test("A change of another setting in the file does not disturb a value that the person is choosing",
          arguments: Entry.allCases)
    func otherSettingInTheMeantime(entry: Entry) async throws {
        let person = try await SettingsPerson("{}", showing: entry.pane)
        person.editor.colorPause = .seconds(60)
        try entry.begin(by: person)
        // Also another one of the 16 grid keys.
        try person.folder.write(#"""
            { "loupe": { "enabled": true }, "grid": { "keys": ["A S D F", "G H J K", "L Semicolon Q W", "E R T 2"] } }
            """#)
        #expect(await eventually { person.settings.loupe.isOn })
        let before = person.settings
        try entry.finish(by: person)
        #expect(await person.waitForTheFile() == nil)
        #expect(person.settings != before && person.settings.loupe.isOn)
        #expect(person.settings.runtime.gridKeys.keys[15] == "2" && person.editor.undoName != nil)
        person.editor.undo()
        #expect(person.settings == before)
    }

    enum Waiting: CaseIterable { case number, color, slider }

    @Test("While a new value waits to be saved, there is no Redo. When it is gone, Redo is there again",
          arguments: Waiting.allCases)
    func redoBesideANewValue(_ value: Waiting) async throws {
        let person = try await SettingsPerson("{}")
        person.editor.colorPause = .seconds(60)
        try person.store.change(.values(["loupe.enabled": true]), name: "Change Loupe")
        person.choose(.undo)
        #expect(person.title(of: .redo) == "Redo Change Loupe")
        person.editor.pane = value == .number ? .behavior : .appearance
        person.layOut()
        switch value {
        case .number: try person.type("7", in: "nudge.step")
        case .color: try person.pick("#AA8855", for: "Structure color")
        case .slider: person.editor.slide(to: ["appearance.opacity": 0.6], in: .opacity)
        }
        #expect(person.title(of: .redo) == nil && person.settings == .defaults)
        switch value {
        case .number: try person.press(.keyEscape, "\u{1b}")
        case .color: person.choose(.undo)
        case .slider:
            // The person lets go where they have begun.
            person.editor.slide(to: ["appearance.opacity": 0.5], in: .opacity)
            person.editor.takeSlider()
        }
        person.choose(.redo)
        #expect(person.settings.loupe.isOn && person.title(of: .undo) == "Undo Change Loupe")
    }

    @Test("A number that waits is out of date when a Redo has changed the same setting")
    func redoBelowARefusedNumber() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("7", in: "nudge.step")
        try person.press(.keyReturn, "\r")
        person.choose(.undo)
        for place in ["nudge.step", "freeMode.scrollLines"] {
            try person.type("0", in: place)
            try person.press(.keyReturn, "\r")
        }
        #expect(person.editor.typed.count == 2)
        person.choose(.redo)
        #expect(try person.text(in: "nudge.step") == "7" && person.text(in: "freeMode.scrollLines") == "0")
        #expect(person.editor.typed.count == 1)
        try person.type("9", in: "nudge.step")
        try person.press(.keyReturn, "\r")
        #expect(person.settings.runtime.nudge.step == 9 && person.store.problem == nil)
    }

    @Test("A refused number is out of date when the person changes the same setting in another way")
    func stepperBesideARefusedNumber() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("0", in: "nudge.step")
        try person.press(.keyReturn, "\r")
        #expect(person.editor.typed.count == 1)
        try person.stepUp("Step")
        #expect(try person.text(in: "nudge.step") == "2" && person.settings.runtime.nudge.step == 2)
        #expect(person.editor.typed.isEmpty && !person.shows("Must be a whole number from 1 to 100."))
    }

    @Test("If the file becomes read-only while a person types, the number does not go without a word")
    func typingIntoALockedFile() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        person.editor.readingTime = .seconds(60)
        person.comeToWindow()
        try person.type("7", in: "nudge.step")
        #expect(chmod(person.folder.path, 0o400) == 0)
        await person.reload()
        person.controller.finish()
        #expect(await person.waitForTheFile() == .readOnly)
        #expect(person.settings == .defaults && person.shows("The settings file is read-only."))
        // The file is right again before the person has read it. The number is lost all the same.
        #expect(chmod(person.folder.path, 0o600) == 0)
        await person.reload()
        let sentence = "Arpino couldn't save your last change. Make it again."
        #expect(person.shows(sentence) && person.announcements == ["The settings file is read-only.", sentence])
        #expect(await person.waitForTheFile() == .changeIsLost)
    }

    @Test("An Undo of a setting that another program has changed since does nothing, and names the setting")
    func undoOfAChangedSetting() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("5", in: "nudge.step")
        person.window.makeFirstResponder(nil)
        await person.waitForTheFile()
        try person.folder.write(#"{ "nudge": { "step": 7 } }"#)
        #expect(await eventually { person.settings.runtime.nudge.step == 7 })
        person.choose(.undo)
        #expect(person.settings.runtime.nudge.step == 7)
        #expect(person.shows("The settings file has changed, so this step isn't possible any more. "
            + "“Step” has another value now."))
        #expect(person.title(of: .undo) == nil)
    }

    @Test("The window says that a change is not in the file. A Quit says it too, until the person has read it here")
    func readingARefusal() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        person.editor.readingTime = .milliseconds(100)
        // The window does not know yet what an editor has just done.
        try person.folder.write(#"{ "actions": { "doubleClick": "O" } }"#)
        try person.store.change(.values(["actions.click": "O"]), name: "Change Click Key")
        await person.waitForTheFile()
        let sentence = try #require(person.store.problem?.sentence)
        #expect(sentence.hasPrefix("The settings file has changed, and your change doesn't fit it any more."))
        // Nobody looks at the window.
        try await Task.sleep(for: .milliseconds(200))
        #expect(person.shows(sentence) && person.announcements.isEmpty && person.store.refusal != nil)
        // Somebody looks at it, but not long enough.
        person.editor.readingTime = .seconds(60)
        person.comeToWindow()
        #expect(person.announcements == [sentence] && person.store.refusal != nil)
        person.leaveWindow()
        try await Task.sleep(for: .milliseconds(50))
        #expect(person.store.refusal != nil)

        person.editor.readingTime = .milliseconds(10)
        person.comeToWindow()
        #expect(await eventually { person.store.refusal == nil })
        #expect(person.shows(sentence) && person.announcements == [sentence], "It stays, and VoiceOver says it once")
        try person.use("W, A, S, D nudge too, while you hold a click key")
        #expect(!person.shows(sentence))
    }

    @Test("VoiceOver reads a problem again when it has come back")
    func problemThatComesBack() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        person.comeToWindow()
        for mode in [0o400, 0o600, 0o400] as [mode_t] {
            #expect(chmod(person.folder.path, mode) == 0)
            for _ in 1...2 { await person.reload() }
        }
        #expect(person.announcements == Array(repeating: "The settings file is read-only.", count: 2))
    }

    @Test("An error in the file comes first. Only after it, the person reads why a change is not in the file")
    func readingARefusalAfterAnError() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        person.editor.readingTime = .milliseconds(10)
        try person.folder.write(#"{ "actions": { "doubleClick": "O" } }"#)
        try person.store.change(.values(["actions.click": "O"]), name: "Change Click Key")
        await person.waitForTheFile()
        let refusal = try #require(person.store.refusal)
        try person.folder.write("{")
        #expect(await eventually { person.store.fileProblem != nil })
        person.comeToWindow()
        try await Task.sleep(for: .milliseconds(100))
        person.layOut()
        #expect(!person.shows(refusal.sentence) && person.store.refusal == refusal)

        try person.folder.write("{}")
        #expect(await eventually { person.store.refusal == nil })
        #expect(person.shows(refusal.sentence))
    }

    @Test("If the window opens behind another app, nobody has read it yet")
    func openingBehindAnotherApp() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        person.editor.readingTime = .milliseconds(10)
        person.comeToWindow()
        person.window.close()
        try person.folder.write(#"{ "actions": { "doubleClick": "O" } }"#)
        try person.store.change(.values(["actions.click": "O"]), name: "Change Click Key")
        await person.waitForTheFile()
        person.openWindow()
        try await Task.sleep(for: .milliseconds(100))
        person.layOut()
        #expect(person.store.refusal != nil && person.announcements.isEmpty)
        let sentence = try #require(person.store.problem?.sentence)
        person.comeToWindow()
        #expect(person.announcements == [sentence])
        #expect(await eventually { person.store.refusal == nil })
    }

    /// macOS reports what happens in the folder of the file, but not in the folders above it.
    @Test("The window looks at the file again whenever it comes to the front")
    func folderAboveIsWritableAgain() async throws {
        let person = try await SettingsPerson()
        #expect(chmod(person.folder.home, 0o500) == 0)
        person.comeToWindow()
        let sentence = "Arpino can't write in the folder \(person.folder.home), so it can't save your settings."
        #expect(await eventually { person.shows(sentence) } && !person.store.canChange)
        person.leaveWindow()
        #expect(chmod(person.folder.home, 0o700) == 0)
        person.comeToWindow()
        #expect(await eventually { person.store.canChange } && !person.shows(sentence))
    }

    @Test("After a read-only folder is writable again, the window does not say any more that it is read-only")
    func readingThatTheFolderIsReadOnly() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        person.editor.readingTime = .milliseconds(10)
        person.comeToWindow()
        let folder = person.folder.home + "/.config/arpino"
        let sentence = "Arpino can't write in the folder \(folder), so it can't save your settings."
        #expect(chmod(folder, 0o500) == 0)
        try person.store.change(.values(["nudge.step": 3]), name: "Change Nudge Step")
        await person.waitForTheFile()
        #expect(await eventually { person.store.refusal == nil })
        #expect(person.shows(sentence))
        #expect(chmod(folder, 0o700) == 0)
        await person.reload()
        #expect(person.editor.problems.isEmpty && !person.shows(sentence) && !person.editor.isLocked)
        #expect(person.announcements == [sentence])
    }

    @Test("A file with an error that is also read-only has two sentences, because an import cannot replace it either")
    func errorInALockedFile() async throws {
        let person = try await SettingsPerson(#"{ "nudge": { "step": "far" } }"#)
        #expect(try person.control("Import…").isEnabled == true)
        #expect(chmod(person.folder.path, 0o400) == 0)
        await person.reload()
        person.comeToWindow()
        let sentence = "The settings file has an error. Line 1, nudge.step: Must be a whole number from 1 to 100. "
            + "The settings file is read-only."
        #expect(person.shows(sentence) && person.announcements == [sentence])
        #expect(try person.control("Import…").isEnabled == false)
    }

    @Test("Show in Finder makes the file if there is none, or else shows the folder that forbids it")
    func showInFinder() async throws {
        let person = try await SettingsPerson(), home = person.folder.home
        #expect(chmod(home, 0o500) == 0)
        await person.reload()
        person.editor.showFile()
        #expect(person.macOS.shownInFinder == [home] && person.store.problem == nil)
        #expect(chmod(home, 0o700) == 0)
        await person.reload()
        person.editor.showFile()
        await person.waitForTheFile()
        #expect(person.macOS.shownInFinder == [home, person.folder.path])
        #expect(person.folder.text() == SettingsDocument.new.text)
        person.editor.showFile()
        #expect(person.macOS.shownInFinder.count == 3 && person.store.problem == nil)
    }

    @Test("Show in Finder waits for the first change of all, and leaves it as it is")
    func showInFinderRightAfterTheFirstChange() async throws {
        let person = try await SettingsPerson()
        try person.store.change(.values(["nudge.step": 3]), name: "Change Nudge Step")
        person.editor.showFile()
        await person.waitForTheFile()
        #expect(person.settings.runtime.nudge.step == 3 && person.title(of: .undo) == "Undo Change Nudge Step")
        #expect(person.macOS.shownInFinder == [person.folder.path])
        #expect(try person.folder.contents == [".config", ".config/arpino", ".config/arpino/config.json"])
    }

    @Test("While Arpino cannot change the file, the panes only show the settings. Then they work again by themselves",
          arguments: SettingsPane.allCases, [true, false])
    func fileThatCannotBeChanged(pane: SettingsPane, isReadOnly: Bool) async throws {
        let person = try await SettingsPerson(#"{ "loupe": { "enabled": true } }"#, showing: pane)
        person.comeToWindow()
        try person.store.change(.values(["nudge.step": 3]), name: "Change Nudge Step")
        await person.waitForTheFile()
        let controls: [NSAccessibility.Role] = [
            .checkBox, .slider, .textField, .popUpButton, .radioButton, .colorWell, .incrementor, .button,
        ]
        // These need no settings file, or they help with a wrong one.
        let alwaysOn = ["Open Arpino at login", "Show in Finder", "Import…", "Export…", "Standard", "High Contrast",
                        "Allow Screen Recording…"]
        func usable() -> [HostedAccessibilityElement] {
            person.elements.filter { element in
                element.role.map(controls.contains) == true && element.isEnabled == true
                    && !alwaysOn.contains(element.label ?? "")
            }
        }
        #expect(!usable().isEmpty && person.title(of: .undo) == "Undo Change Nudge Step")

        if isReadOnly {
            #expect(chmod(person.folder.path, 0o400) == 0)
            await person.reload()
        } else {
            try person.folder.write(#"{ "nudge": { "step": "far" } }"#)
            #expect(await eventually { person.store.problem != nil })
        }
        person.layOut()
        let sentence = isReadOnly ? "The settings file is read-only."
            : "The settings file has an error. Line 1, nudge.step: Must be a whole number from 1 to 100."
        #expect(person.shows(sentence) && person.announcements.last == sentence)
        #expect(usable().map(\.label) == [] && person.title(of: .undo) == nil)

        #expect(chmod(person.folder.path, 0o600) == 0)
        try person.folder.write(#"{ "nudge": { "step": 4 } }"#)
        #expect(await eventually { person.settings.runtime.nudge.step == 4 && person.store.canChange })
        #expect(!person.shows(sentence) && !usable().isEmpty)
    }

    // MARK: VoiceOver

    @Test("VoiceOver has a name for each control of the open pane, and finds none of another pane",
          arguments: SettingsPane.allCases)
    func names(of pane: SettingsPane) async throws {
        let person = try await SettingsPerson(#"{ "loupe": { "enabled": true } }"#, showing: pane)
        let controls: [NSAccessibility.Role] = [
            .checkBox, .slider, .textField, .popUpButton, .radioButton, .colorWell, .incrementor, .image,
        ]
        let elements = person.elements
        for element in elements where element.role.map(controls.contains) == true {
            #expect(element.label?.isEmpty == false, "\(element.role?.rawValue ?? "") \(element.identifier)")
        }
        // The arrows of a scroll bar and of a stepper have no name of their own.
        let buttons = elements.filter { $0.role == .button && !"\(type(of: $0.object))".hasPrefix("NSAccessibility") }
        #expect(buttons.allSatisfy { $0.label?.isEmpty == false })
        let headings = elements.filter { $0.role?.rawValue == "AXHeading" }.compactMap(\.label)
        #expect(headings.first == pane.rawValue)
        #expect(SettingsPane.allCases.filter { headings.contains($0.rawValue) } == [pane])
    }

    // MARK: What macOS decides

    @Test("Only the button asks for the screen recording permission, never the settings file")
    func screenRecording() async throws {
        let person = try await SettingsPerson("{}")
        let button = "Allow Screen Recording…"
        #expect(!person.shows(button))
        try person.folder.replace(with: #"{ "loupe": { "enabled": true } }"#)
        #expect(await eventually { person.settings.loupe.isOn })
        person.editor.use(ImportedSettings(name: "a", document: try SettingsDocument(#"{"loupe":{"enabled":true}}"#)))
        person.macOS.comeBack()
        #expect(person.shows(button) && person.macOS.screenRecordingRequests == 0)

        // Some people let another program write the file. The permission has nothing to do with it.
        await person.waitForTheFile()
        #expect(chmod(person.folder.path, 0o400) == 0)
        await person.reload()
        #expect(person.editor.isLocked)
        #expect(try person.control("Enlarge the chosen square").isEnabled == false)
        try person.use(button)
        #expect(person.macOS.screenRecordingRequests == 1)
        #expect(person.announcements.last?.hasPrefix("If macOS doesn't ask, turn Arpino on in System Settings") == true)
        person.macOS.allowsScreenRecording = true
        person.macOS.comeBack()
        #expect(!person.shows(button))
    }

    @Test("The login switch shows what macOS says, not what the person has asked for")
    func loginItem() async throws {
        let person = try await SettingsPerson("{}")
        let name = "Open Arpino at login"
        let approve = "Approve Arpino in System Settings → General → Login Items & Extensions."
        #expect(try person.control(name).isOn == false)
        for isOn in [true, false, true] {
            try person.use(name)
            #expect(try person.control(name).isOn == isOn)
        }
        person.macOS.refusesLoginItem = true
        try person.use(name)
        #expect(try person.control(name).isOn == true && person.shows("macOS didn't accept this change."))

        // Without the approval, macOS refuses the switch, and only the way to the approval helps.
        person.macOS.loginItem = .requiresApproval
        person.macOS.comeBack()
        #expect(try person.control(name).isOn == true && person.shows(approve))
        try person.use(name)
        #expect(person.shows(approve) && !person.shows("macOS didn't accept this change."))
        #expect(person.editor.undoName == nil, "macOS keeps this one, so Undo cannot take it back")
    }
}
