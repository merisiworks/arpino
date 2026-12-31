import ArpinoCore
import Foundation
import Testing
@testable import ArpinoLinuxLogic

struct LinuxProfileEditorTests {
    private final class Files {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let packaged: Data
        var active: URL { root.appendingPathComponent("arpino/config.json") }
        var selection: URL { root.appendingPathComponent("Mac.json") }
        var backups: [Data] {
            ((try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("arpino/backups"),
                                                          includingPropertiesForKeys: nil)) ?? [])
                .compactMap { try? Data(contentsOf: $0) }
        }
        init() throws {
            packaged = try Data(contentsOf: AppRig.packagedDefault)
            try FileManager.default.createDirectory(at: active.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        func editor() throws -> LinuxProfileEditor { try LinuxProfileEditor(root: root.path, packaged: packaged) }
        deinit { try? FileManager.default.removeItem(at: root) }
    }

    @Test func commentsAndOmittedDefaultsSurviveSaveUndoAndRedo() throws {
        let files = try Files(), bytes = Data("{\n // my keyboard\n \"actions\": {\"rightClick\":\"I\"}\n}\n".utf8)
        try bytes.write(to: files.active)
        let editor = try files.editor()
        try editor.edit(Data("{}".utf8))
        #expect(!editor.canUndo && files.backups.isEmpty)
        try editor.edit(Data(#"{"freeMode.scrollLines":5,"controls.guided":false}"#.utf8))
        let edited = try Data(contentsOf: files.active)
        let text = String(decoding: edited, as: UTF8.self)
        #expect(text.contains("// my keyboard") && !text.contains("shortcuts") && !text.contains("appearance"))
        #expect(editor.document.settings.runtime.freeMode.scrollLines == 5)
        #expect(!editor.document.settings.runtime.isGuided && files.backups == [bytes])
        try editor.undo()
        #expect(try Data(contentsOf: files.active) == bytes)
        #expect(!editor.canUndo && editor.canRedo)
        try editor.undo(redo: true)
        #expect(try Data(contentsOf: files.active) == edited)
        #expect(editor.canUndo && !editor.canRedo)
        try editor.undo()
        try editor.edit(Data(#"{"drag":null}"#.utf8))
        #expect(!editor.canRedo && editor.document.settings.runtime.dragControl == nil)
        #expect(files.backups == [bytes])
    }

    @Test func importStillBacksUpTheReviewedFileAfterAutosaves() throws {
        let files = try Files()
        let original = Data("{}".utf8)
        try original.write(to: files.active)
        let editor = try files.editor()
        for step in 2...6 {
            try editor.edit(Data("{\"nudge.step\":\(step)}".utf8))
        }
        let reviewed = try Data(contentsOf: files.active)
        #expect(files.backups == [original])
        try Data(#"{"actions":{"rightClick":"I"}}"#.utf8).write(to: files.selection)
        let transfer = try editor.reviewConfiguration(at: files.selection.path, operation: .importSettings)
        try editor.applyConfigurationReview(transfer.id)
        #expect(files.backups.count == 2 && files.backups.contains(reviewed))
    }

    @Test func conflictsAndUnreviewedChangesNeverReplaceSavedBytes() throws {
        let files = try Files(), editor = try files.editor()
        for change in [#"{"actions.rightClick":"A"}"#, #"{"nudge.step":0}"#, #"{"nudge..step":5}"#,
                       #"{"unknown":12}"#, #"{"grid.keys":[["A"]]}"#, #"{"controls.guided":"false"}"#] {
            #expect(throws: (any Error).self) { try editor.edit(Data(change.utf8)) }
        }
        #expect(!FileManager.default.fileExists(atPath: files.active.path))
        try editor.edit(Data(#"{"shortcuts.freeMode":"F13","actions.rightClick":"I"}"#.utf8))
        let changed = Data(#"{"freeMode":{"scrollLines":6}}"#.utf8)
        try changed.write(to: files.active)
        #expect(throws: LinuxSettingsError.changed) { try editor.undo() }
        #expect(throws: LinuxSettingsError.changed) { try editor.edit(Data(#"{"nudge.step":3}"#.utf8)) }
        #expect(try Data(contentsOf: files.active) == changed)
        #expect(files.backups.isEmpty)
    }

    @Test func appearancePreviewAndPaletteResetUseTheSameTintsAsTheGrid() throws {
        let files = try Files(), editor = try files.editor()
        let preview = try #require(editor.respond(to: "{}")["theme"] as? [String: Any])
        let backdrop = Colorway.arpino.color(of: .backdrop, in: .standard)
        let selection = Colorway.arpino.color(of: .selection, in: .standard)
        #expect(preview["background"] as? String == backdrop)
        #expect(preview["selection"] as? String == selection)
        #expect(!editor.hasSavedConfiguration)

        // Even the previous palette values are valid explicit choices.
        let patch = ##"""
        {"appearance.translucent":true,
         "appearance.colors.backdrop":"#08111AB8","appearance.colors.selection":"#0E749066"}
        """##
        try editor.edit(Data(patch.utf8))
        let saved = try files.editor().document.settings.appearance
        #expect(saved.isTranslucent)
        #expect(saved.color(of: .backdrop, in: .standard) == "#08111AB8")
        #expect(saved.color(of: .selection, in: .standard) == "#0E749066")
        try editor.edit(Data(#"{"appearance.colorway":"dracula"}"#.utf8))
        #expect(editor.document.settings.appearance.color(of: .backdrop, in: .standard) == "#282A36B8")
        try editor.edit(Data(#"{"appearance.colorway":"arpino"}"#.utf8))
        let reset = try files.editor().document.settings.appearance
        #expect(reset.isTranslucent && reset.standard.colors.isEmpty)
        #expect(reset.color(of: .backdrop, in: .standard) == backdrop)
        #expect(reset.color(of: .selection, in: .standard) == selection)
    }

    @Test func editsGroupGridRowsAndColorwaysAndPreserveUserColors() throws {
        let files = try Files(), editor = try files.editor()
        try editor.edit(Data(##"{"appearance.colors.moveMark":"#543210","appearance.highContrast.colors.dragMark":"#FEDCBA"}"##.utf8))
        try editor.edit(Data(#"{"grid.keys":[["S","A","D","F"],["G","H","J","K"],["L","Semicolon","Q","W"],["E","R","T","Y"]]}"#.utf8))
        let settings = editor.document.settings
        #expect(settings.values["grid.keys.0"] == "S A D F")
        #expect(settings.appearance.color(of: .moveMark, in: .standard) == "#543210")
        #expect(settings.appearance.color(of: .dragMark, in: .highContrast) == "#FEDCBA")
        try editor.edit(Data(#"{"appearance.colorway":"gorp"}"#.utf8))
        let look = editor.document.settings.appearance
        #expect(look.colorway == .gorp && look.standard.colors.isEmpty && look.highContrast.colors.isEmpty)
        try editor.undo()
        #expect(editor.document.settings == settings)
    }

    @Test func oldGuidanceAloneSurvivesFirstEditAndStopsOverridingPublicSettings() throws {
        let files = try Files()
        let store = try LinuxProfileStore(root: files.root.path, legacyDefault: files.packaged)
        #expect(LinuxGuidanceSettings(enabled: false, automaticMove: false).save(root: files.root.path))
        let original = try store.load()
        #expect(original.isLegacy && !original.settings.runtime.isGuided && !original.settings.runtime.movesToOnlyControl)
        #expect(try store.read() == nil)
        let editor = try files.editor()
        try editor.edit(Data(#"{"nudge.step":3}"#.utf8))
        #expect(LinuxGuidanceSettings().save(root: files.root.path))
        let current = try store.load()
        #expect(!current.isLegacy && !current.settings.runtime.isGuided && !current.settings.runtime.movesToOnlyControl)
        #expect(files.backups.isEmpty)
        try Data("{}".utf8).write(to: files.active)
        #expect(LinuxGuidanceSettings(enabled: false).save(root: files.root.path))
        #expect(try store.load().settings == LinuxProfile.defaults)
    }

    @Test func migrationUsesLatestGuidanceAndKeepsExactBackup() throws {
        let files = try Files()
        try files.packaged.write(to: files.active)
        let editor = try files.editor()
        #expect(try Data(contentsOf: files.active) == files.packaged)
        #expect(LinuxGuidanceSettings(enabled: false).save(root: files.root.path))
        #expect(throws: LinuxSettingsError.changed) { try editor.edit(Data(#"{"nudge.step":3}"#.utf8)) }
        let current = try files.editor()
        try current.edit(Data(#"{"nudge.step":3}"#.utf8))
        let migrated = try LinuxProfile(Data(contentsOf: files.active))
        #expect(!migrated.isLegacy && !migrated.settings.runtime.isGuided)
        #expect(files.backups == [files.packaged])
    }

    @Test func sharedMacFileImportsCommentsAndGuardsBothIdentities() throws {
        let files = try Files(), editor = try files.editor()
        try editor.edit(Data(#"{"appearance.opacity":0.9}"#.utf8))
        let before = try Data(contentsOf: files.active)
        let bytes = Data("{ // shared with Mac\n \"shortcuts\":{\"grid\":\"tap rightCommand\"}, \"appearance\":{\"opacity\":0.6} }".utf8)
        try bytes.write(to: files.selection)
        func review() throws -> LinuxProfileEditor.Review {
            try editor.reviewConfiguration(at: files.selection.path, operation: .importSettings)
        }
        let first = try review()
        #expect(first.changes.contains { $0["path"] == "shortcuts.grid" })
        try bytes.write(to: files.selection, options: .atomic)
        #expect(throws: LinuxSettingsError.selectionChanged) { try editor.applyConfigurationReview(first.id) }
        #expect(throws: LinuxSettingsError.noReview) { try editor.applyConfigurationReview(first.id) }
        let second = try review()
        try before.write(to: files.active, options: .atomic)
        #expect(throws: LinuxSettingsError.changed) { try editor.applyConfigurationReview(second.id) }
        let third = try review()
        try editor.applyConfigurationReview(third.id)
        #expect(try Data(contentsOf: files.active) == bytes)
        #expect(files.backups == [before])
        let export = files.root.appendingPathComponent("export.json")
        try editor.exportSavedConfiguration(to: export.path)
        #expect(try Data(contentsOf: export) == bytes)
        #expect(throws: LinuxSettingsError.exportExists) { try editor.exportSavedConfiguration(to: export.path) }
    }

    @Test func exportWithoutALayoutLeavesSettingsAloneAndChecksForExternalCreation() throws {
        let files = try Files()
        try FileManager.default.removeItem(at: files.active.deletingLastPathComponent())
        let editor = try files.editor()
        let copy = files.root.appendingPathComponent("defaults.json")
        try editor.exportSavedConfiguration(to: copy.path)
        #expect(try LinuxProfile(Data(contentsOf: copy)).settings == LinuxProfile.defaults)
        #expect(!FileManager.default.fileExists(atPath: files.active.deletingLastPathComponent().path))
        #expect(!editor.canUndo && files.backups.isEmpty)
        try FileManager.default.createDirectory(at: files.active.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: files.active)
        #expect(throws: LinuxSettingsError.changed) { try editor.exportSavedConfiguration(to: files.selection.path) }
        #expect(!FileManager.default.fileExists(atPath: files.selection.path))
    }

    @Test func damagedFileNeedsExplicitRestoreAndNewerVersionsAreProtected() throws {
        let files = try Files(), damaged = Data("{ bad file".utf8)
        try damaged.write(to: files.active)
        try Data("{}".utf8).write(to: files.selection)
        let editor = try files.editor()
        #expect(editor.recoveryOnly)
        #expect(throws: LinuxSettingsError.invalid) { try editor.edit(Data(#"{"nudge.step":3}"#.utf8)) }
        let review = try editor.reviewConfiguration(at: files.selection.path, operation: .restore)
        #expect(review.repair)
        try editor.applyConfigurationReview(review.id)
        #expect(files.backups == [damaged])
        try Data(#"{"schemaVersion":2}"#.utf8).write(to: files.active)
        #expect(throws: LinuxSettingsError.sourceIncompatible) { try files.editor() }
    }
}
