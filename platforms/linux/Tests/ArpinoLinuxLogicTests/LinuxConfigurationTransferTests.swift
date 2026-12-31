import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing
@testable import ArpinoLinuxLogic

struct LinuxConfigurationTransferTests {
    private final class Place {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let linux: Data
        let mac: Data
        var directory: URL { root.appendingPathComponent("arpino") }
        var live: URL { directory.appendingPathComponent("config.json") }
        var chosen: URL { root.appendingPathComponent("Layout 1.json") }
        var backup: URL { root.appendingPathComponent("Backup.json") }
        var backups: [URL] {
            (try? FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("backups"),
                                                         includingPropertiesForKeys: nil)) ?? []
        }

        init() throws {
            linux = try Data(contentsOf: AppRig.packagedDefault)
            let platforms = AppRig.packagedDefault.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            mac = try Data(contentsOf: platforms.appendingPathComponent("linux/Tests/Fixtures/config-v1.macos.default.json"))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        func editor() throws -> LinuxSettingsEditor {
            try LinuxSettingsEditor(root: root.path, packaged: linux, allowRecovery: true)
        }

        func change(_ data: Data, _ old: String, _ new: String) throws -> Data {
            let result = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: old, with: new).utf8)
            try #require(result != data)
            return result
        }

        deinit { try? FileManager.default.removeItem(at: root) }
    }

    @Test func publicMacExportUsesTheSameFieldsAndTranslatesOnlyStandaloneTaps() throws {
        let p = try Place(), editor = try p.editor()
        try p.mac.write(to: p.chosen)
        #expect(throws: LinuxSettingsError.noChange) {
            try editor.reviewConfiguration(at: p.chosen.path, operation: .importSettings)
        }
        var data = try p.change(p.mac, "rightOption", "rightCommandTemp")
        data = try p.change(data, "rightCommand\"", "rightOption\"")
        data = try p.change(data, "rightCommandTemp", "rightCommand")
        data = try p.change(data, "\"masterOpacity\": 0.5", "\"masterOpacity\": 0.75")
        let source = try #require(ConfigurationCompiler.compileCompleteMacOSDocument(ConfigurationDocument(data: data))
            .normalizedConfiguration)
        try source.canonicalJSON().write(to: p.chosen)
        let review = try editor.reviewConfiguration(at: p.chosen.path, operation: .importSettings)
        #expect(review.sourceProfile == .macOS && review.createsFile && !review.replacesDamagedFile)
        #expect(review.changes.map(\.pointer) == [
            "/activation/modifier", "/appearance/backdrop/masterOpacity", "/quickActivation/modifier"
        ])
        #expect(!FileManager.default.fileExists(atPath: p.live.path))
        try editor.applyConfigurationReview(review.id)
        let saved = try Data(contentsOf: p.live)
        let config = try #require(ConfigurationCompiler.compileCompleteDocument(
            ConfigurationDocument(data: saved), requestedPlatform: .linux).normalizedConfiguration)
        #expect(config.activationShortcuts()?.gestures.display?.modifier == .rightAlt)
        #expect(config.activationShortcuts()?.gestures.quick?.modifier == .rightControl)
        #expect(try Data(contentsOf: p.chosen) == source.canonicalJSON())
        #expect(p.backups.isEmpty)
        #expect(!LinuxPointerActionsStore(root: p.root.path).savedOn)
        #expect(throws: LinuxSettingsError.noReview) { try editor.applyConfigurationReview(review.id) }
    }

    @Test func pressChordsKeepSuperAndRestoreRefusesAMacDocument() throws {
        let p = try Place(), editor = try p.editor()
        var object = try #require(JSONSerialization.jsonObject(with: p.mac) as? [String: Any])
        object["activation"] = ["trigger": "press", "key": "Space", "modifiers": ["meta", "shift"]] as [String: Any]
        try JSONSerialization.data(withJSONObject: object).write(to: p.chosen)
        #expect(throws: LinuxSettingsError.transferMac) {
            try editor.reviewConfiguration(at: p.chosen.path, operation: .restore)
        }
        let review = try editor.reviewConfiguration(at: p.chosen.path, operation: .importSettings)
        try editor.applyConfigurationReview(review.id)
        let saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: p.live)) as? [String: Any])
        let binding = try #require(saved["activation"] as? [String: Any])
        #expect(binding["modifiers"] as? [String] == ["meta", "shift"])
        #expect(saved["platformProfile"] as? String == "linux")
    }

    @Test func exportAndRestoreSaveCanonicalBytesAndPreservePreferencesAndOriginal() throws {
        let p = try Place()
        let preferences = LinuxPointerActionsStore(root: p.root.path)
        #expect(preferences.save(true))
        let existing = try p.change(p.linux, "\"clickDownMilliseconds\": 12", "\"clickDownMilliseconds\": 17")
        try existing.write(to: p.live)
        let editor = try p.editor()
        try editor.exportSavedConfiguration(to: p.backup.path)
        let exported = try Data(contentsOf: p.backup)
        let snapshot = try #require(ConfigurationCompiler.compileCompleteDocument(
            ConfigurationDocument(data: existing), requestedPlatform: .linux).normalizedConfiguration)
        #expect(exported == snapshot.canonicalJSON())
        #expect(throws: LinuxSettingsError.exportExists) { try editor.exportSavedConfiguration(to: p.backup.path) }
        #expect(try Data(contentsOf: p.backup) == exported)
        let attributes = try FileManager.default.attributesOfItem(atPath: p.backup.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        try p.linux.write(to: p.chosen)
        #expect(throws: LinuxSettingsError.transferScope) {
            try editor.reviewConfiguration(at: p.chosen.path, operation: .importSettings)
        }
        let restore = try editor.reviewConfiguration(at: p.chosen.path, operation: .restore)
        #expect(restore.changes.map(\.pointer) == ["/pointer/clickDownMilliseconds"])
        try editor.applyConfigurationReview(restore.id)
        let firstBackup = try #require(p.backups.first)
        #expect(try Data(contentsOf: firstBackup) == existing)
        let undo = try editor.reviewConfiguration(at: p.backup.path, operation: .restore)
        try editor.applyConfigurationReview(undo.id)
        #expect(try Data(contentsOf: p.live) == exported)
        #expect(p.backups.count == 2 && preferences.savedOn)
    }

    @Test func movementAndNudgeRoundTripWithoutExtendingTheMacScope() throws {
        let p = try Place(), editor = try p.editor()
        let patch = Data(#"""
        {"freeMode.autoOffSeconds":13,"freeMode.easeInMilliseconds":350,"scroll.continuousLogicalUnitsPerSecond":960,
         "pointer.nudgeStepLogicalUnits":2.5,"grid.finalKeyHoldMilliseconds":450,"grid.enableWASDWhileHoldingSpace":true}
        """#.utf8)
        try editor.review(patch)
        try editor.applyReviewed()
        try editor.exportSavedConfiguration(to: p.chosen.path)
        let saved = try Data(contentsOf: p.chosen)
        func complete(_ data: Data) throws -> NormalizedConfiguration {
            try #require(ConfigurationCompiler.compileCompleteDocument(
                ConfigurationDocument(data: data), requestedPlatform: .linux).normalizedConfiguration)
        }
        let source = try complete(saved), defaults = try complete(p.linux)
        #expect(!source.isNativeSettingsScope(comparedTo: defaults))
        #expect(source.isLinuxSettingsScope(comparedTo: defaults))
        #expect(source.nudgeBehaviorSettings() == NudgeBehaviorSettings(stepLogicalUnits: 2.5, holdMilliseconds: 450,
                                                                      enableWASDWhileHoldingSpace: true))
        try p.linux.write(to: p.live)
        let fresh = try p.editor()
        let review = try fresh.reviewConfiguration(at: p.chosen.path, operation: .importSettings)
        #expect(review.changes.count == 6)
        try fresh.applyConfigurationReview(review.id)
        #expect(try Data(contentsOf: p.live) == saved)
    }

    @Test func draftCancelAndFailedReviewNeverAuthorizeAWrite() throws {
        let p = try Place(), editor = try p.editor()
        #expect(throws: LinuxSettingsError.noSavedFile) { try editor.exportSavedConfiguration(to: p.backup.path) }
        try p.linux.write(to: p.chosen)
        let first = try editor.reviewConfiguration(at: p.chosen.path, operation: .restore)
        editor.cancelConfigurationReview()
        #expect(throws: LinuxSettingsError.noReview) { try editor.applyConfigurationReview(first.id) }
        let second = try editor.reviewConfiguration(at: p.chosen.path, operation: .restore)
        try editor.review(Data(#"{"appearance.showOnScreenHints":false}"#.utf8))
        #expect(throws: LinuxSettingsError.noReview) { try editor.applyConfigurationReview(second.id) }
        #expect(throws: LinuxSettingsError.draftOpen) { try editor.exportSavedConfiguration(to: p.backup.path) }
        #expect(throws: LinuxSettingsError.draftOpen) { try editor.reviewConfiguration(at: p.chosen.path, operation: .restore) }
        try editor.review(Data("{}".utf8))
        for bad in [try p.change(p.linux, "\"schemaVersion\": 1", "\"schemaVersion\": 1, \"schemaVersion\": 1"),
                    try p.change(p.linux, "rightControl", "rightAlt"), Data("{}".utf8)] {
            try p.linux.write(to: p.chosen)
            let pending = try editor.reviewConfiguration(at: p.chosen.path, operation: .restore)
            try bad.write(to: p.chosen)
            #expect(throws: LinuxSettingsError.self) { try editor.reviewConfiguration(at: p.chosen.path, operation: .restore) }
            #expect(throws: LinuxSettingsError.noReview) { try editor.applyConfigurationReview(pending.id) }
        }
        #expect(!FileManager.default.fileExists(atPath: p.live.path))
    }

    @Test(arguments: [true, false])
    func rechecksBothFilesEvenWhenTheNewFileHasTheSameBytes(_ replaceLive: Bool) throws {
        let p = try Place()
        try p.linux.write(to: p.live)
        let changed = try p.change(p.linux, "\"lineStep\": 3", "\"lineStep\": 5")
        try changed.write(to: p.chosen)
        let editor = try p.editor()
        let pending = try editor.reviewConfiguration(at: p.chosen.path, operation: .importSettings)
        let file = replaceLive ? p.live : p.chosen
        try Data(contentsOf: file).write(to: file, options: .atomic)
        let failure: LinuxSettingsError = replaceLive ? .changed : .selectionChanged
        #expect(throws: failure) { try editor.applyConfigurationReview(pending.id) }
        #expect(try Data(contentsOf: p.live) == p.linux)
        #expect(p.backups.isEmpty)
    }

    @Test func linksAliasesOversizeAndOtherVersionsAreRejected() throws {
        let p = try Place()
        try p.linux.write(to: p.live)
        let editor = try p.editor()
        #expect(throws: LinuxSettingsError.exportFolder) {
            try editor.exportSavedConfiguration(to: p.directory.appendingPathComponent("user.json").path)
        }
        #expect(throws: LinuxSettingsError.transferFile) {
            try editor.reviewConfiguration(at: p.live.path, operation: .restore)
        }
        try FileManager.default.createSymbolicLink(at: p.chosen, withDestinationURL: p.live)
        #expect(throws: LinuxSettingsError.transferFile) {
            try editor.reviewConfiguration(at: p.chosen.path, operation: .importSettings)
        }
        #expect(throws: LinuxSettingsError.exportExists) { try editor.exportSavedConfiguration(to: p.chosen.path) }
        try Data(repeating: 0, count: 65_537).write(to: p.backup)
        #expect(throws: LinuxSettingsError.transferFile) { try editor.reviewConfiguration(at: p.backup.path, operation: .restore) }
        try p.change(p.linux, "\"schemaVersion\": 1", "\"schemaVersion\": 2").write(to: p.backup)
        #expect(throws: LinuxSettingsError.transferVersion) { try editor.reviewConfiguration(at: p.backup.path, operation: .restore) }
        #expect(try Data(contentsOf: p.live) == p.linux)
        try FileManager.default.removeItem(at: p.chosen)
        try FileManager.default.linkItem(at: p.backup, to: p.chosen)
        #expect(throws: LinuxSettingsError.transferFile) { try editor.reviewConfiguration(at: p.backup.path, operation: .restore) }
    }

    @Test func restoreCanRepairADamagedFileButRefusesForeignOrNewerFiles() throws {
        let p = try Place()
        let damaged = Data("{broken".utf8)
        try damaged.write(to: p.live)
        let editor = try p.editor()
        #expect(editor.recoveryOnly)
        try p.linux.write(to: p.chosen)
        #expect(throws: LinuxSettingsError.invalid) { try editor.reviewConfiguration(at: p.chosen.path, operation: .importSettings) }
        let pending = try editor.reviewConfiguration(at: p.chosen.path, operation: .restore)
        #expect(pending.replacesDamagedFile && !pending.changes.isEmpty && !pending.createsFile)
        try editor.applyConfigurationReview(pending.id)
        let previous = try #require(p.backups.first)
        #expect(try Data(contentsOf: previous) == damaged)
        #expect(!editor.recoveryOnly && editor.hasSavedConfiguration)
        #expect(try !p.editor().recoveryOnly)
        try p.mac.write(to: p.live)
        #expect(throws: LinuxSettingsError.sourceIncompatible) { try p.editor() }
        try p.change(p.linux, "\"defaultProfileVersion\": 1", "\"defaultProfileVersion\": 2").write(to: p.live)
        #expect(throws: LinuxSettingsError.sourceIncompatible) { try p.editor() }
    }
}
