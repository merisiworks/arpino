import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing

@testable import ArpinoLinuxLogic

/// Real files in a folder of their own.
struct LinuxConfigurationFolderTests {
    private final class Place {
        let root = NSTemporaryDirectory() + "arpino-settings-\(UUID().uuidString)"
        let paths: WindowsConfigurationPaths
        let files = makeLinuxConfigurationFileSystem()
        let manager = FileManager.default
        init() throws {
            paths = try #require(LinuxConfigurationLocation.paths(root: root))
            try manager.createDirectory(atPath: paths.directory, withIntermediateDirectories: true)
        }
        deinit { try? manager.removeItem(atPath: root) }
        func put(_ text: String, at path: String) throws { try Data(text.utf8).write(to: URL(fileURLWithPath: path)) }
        func text(_ path: String) -> String? { (try? String(contentsOfFile: path, encoding: .utf8)) }
    }

    @Test func linuxDefaultsTrackThePublicMacLayoutAndUsePCOpeningKeys() throws {
        let root = AppRig.packagedDefault.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let packaged = try Data(contentsOf: AppRig.packagedDefault)
        let mac = try Data(contentsOf: root.appendingPathComponent("linux/Tests/Fixtures/config-v1.macos.default.json"))
        let document = ConfigurationDocument(data: packaged)
        let normalized = try #require(ConfigurationCompiler.compileCompleteDocument(
            document, requestedPlatform: .linux).normalizedConfiguration)
        #expect(ConfigurationCompiler.compileCompleteWindowsDocument(document).normalizedConfiguration == nil)
        #expect(ConfigurationCompiler.compileCompleteMacOSDocument(document).normalizedConfiguration == nil)
        #expect(normalized.activationShortcuts() != nil)
        func portable(_ data: Data) throws -> NSDictionary {
            var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            for key in ["platformProfile", "activation", "quickActivation", "dialogActivation", "pauseToggle"] {
                fields.removeValue(forKey: key)
            }
            return fields as NSDictionary
        }
        #expect(try portable(packaged) == portable(mac))
    }

    @Test func firstWelcomeCreatesOnePrivateMarkerWithoutChangingTheLayoutOrActions() throws {
        let place = try Place()
        let path = place.paths.directory + "/getting-started.json"
        try place.manager.removeItem(atPath: place.paths.directory)
        #expect(LinuxFirstRunWelcome.claim(root: place.root))
        let attributes = try place.manager.attributesOfItem(atPath: path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(place.text(path) == #"{"version":1,"automaticOffersSuppressed":true}"#)
        #expect(!LinuxFirstRunWelcome.claim(root: place.root))
        #expect(try place.manager.contentsOfDirectory(atPath: place.paths.directory) == ["getting-started.json"])
        #expect(!LinuxPointerActionsStore(root: place.root).savedOn)
    }

    @Test func firstWelcomeLeavesUnreadableOrReplacedPreferencesAlone() throws {
        let place = try Place()
        let path = place.paths.directory + "/getting-started.json"
        #expect(!LinuxFirstRunWelcome.claim(root: nil))
        #expect(!LinuxFirstRunWelcome.claim(root: "relative"))
        for text in ["", "{broken", #"{"version":2,"automaticOffersSuppressed":false}"#] {
            try place.put(text, at: path)
            #expect(!LinuxFirstRunWelcome.claim(root: place.root))
            #expect(place.text(path) == text)
        }
        try place.manager.removeItem(atPath: path)
        try place.manager.createSymbolicLink(atPath: path, withDestinationPath: place.paths.configurationFile)
        #expect(!LinuxFirstRunWelcome.claim(root: place.root))
        #expect(!place.manager.fileExists(atPath: place.paths.configurationFile))
        try place.manager.removeItem(atPath: place.paths.directory)
        try place.put("occupied", at: place.paths.directory)
        #expect(!LinuxFirstRunWelcome.claim(root: place.root))
        #expect(place.text(place.paths.directory) == "occupied")
    }

    @Test func concurrentLaunchesCanOnlyOfferTheGuideOnce() async throws {
        let place = try Place()
        let root = place.root
        let offers = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<24 { group.addTask { LinuxFirstRunWelcome.claim(root: root) } }
            var offered = 0
            for await result in group where result { offered += 1 }
            return offered
        }
        #expect(offers == 1)
        #expect(try place.manager.contentsOfDirectory(atPath: place.paths.directory) == ["getting-started.json"])
    }

    @Test func guidanceSavesImmediatelyWithoutApplyingDiscardingOrBackingUpADraft() throws {
        let place = try Place()
        let packaged = try Data(contentsOf: AppRig.packagedDefault)
        let editor = try LinuxSettingsEditor(root: place.root, packaged: packaged)
        #expect(editor.guidance == LinuxGuidanceSettings())
        _ = try editor.review(Data(#"{"appearance.showOnScreenHints":false}"#.utf8))
        for choice in [LinuxGuidanceSettings(automaticMove: false), LinuxGuidanceSettings(enabled: false, automaticMove: false)] {
            try editor.saveGuidance(choice)
            #expect(LinuxGuidanceSettings.saved(root: place.root) == choice)
            #expect(editor.guidance == choice && editor.document == packaged)
            #expect(!place.manager.fileExists(atPath: place.paths.configurationFile))
            #expect(!place.manager.fileExists(atPath: place.paths.backupsDirectory))
        }
        try editor.applyReviewed()
        #expect(place.manager.fileExists(atPath: place.paths.configurationFile))
        #expect(!LinuxPointerActionsStore(root: place.root).savedOn)
        #expect(try LinuxSettingsEditor(root: place.root, packaged: packaged).guidance == editor.guidance)
    }

    @Test func guidanceRefusesConcurrentOrUnreadableChoicesWithoutBlockingLayoutEdits() throws {
        let place = try Place()
        let data = try Data(contentsOf: AppRig.packagedDefault)
        let editor = try LinuxSettingsEditor(root: place.root, packaged: data)
        let other = LinuxGuidanceSettings(enabled: false, automaticMove: false)
        #expect(other.save(root: place.root))
        #expect(throws: LinuxSettingsError.changed) { try editor.saveGuidance(.init()) }
        #expect(LinuxGuidanceSettings.saved(root: place.root) == other)
        let path = place.paths.directory + "/guidance.json"
        try place.put("{", at: path)
        let broken = try LinuxSettingsEditor(root: place.root, packaged: data)
        #expect(broken.guidance == nil)
        #expect(throws: LinuxSettingsError.unreadable) { try broken.saveGuidance(.init()) }
        #expect(place.text(path) == "{")
        _ = try broken.review(Data(#"{"appearance.showOnScreenHints":false}"#.utf8))
        try broken.applyReviewed()
        #expect(place.manager.fileExists(atPath: place.paths.configurationFile))
    }

    @Test func linuxAcceptsLegacyUserAndRecoveryFilesButRequiresItsOwnPackagedProfile() throws {
        let place = try Place()
        let data = try Data(contentsOf: AppRig.packagedDefault)
        let linux = String(decoding: data, as: UTF8.self)
        let legacy = linux.replacingOccurrences(of: "\"linux\"", with: "\"windows\"")
        let loader = WindowsConfigurationLoader(
            paths: place.paths, fileSystem: place.files, packagedDefault: data, profile: .linux)
        for settings in [linux, legacy] {
            try place.put(settings, at: place.paths.configurationFile)
            guard case .running(let loaded) = loader.load() else { Issue.record("could not load settings"); return }
            #expect(loaded.source == .user && loaded.problem == nil)
            try loader.persist(#require(loaded.persistLastKnownGood))
            #expect(place.text(place.paths.configurationFile) == settings)
            #expect(place.text(place.paths.lastKnownGoodFile) == settings)
            try place.put("{", at: place.paths.configurationFile)
            guard case .running(let recovered) = loader.load() else { Issue.record("lost recovery file"); return }
            #expect(recovered.source == .lastKnownGood && recovered.configuration == loaded.configuration)
        }
        try place.manager.removeItem(atPath: place.paths.configurationFile)
        let wrong = WindowsConfigurationLoader(
            paths: place.paths, fileSystem: place.files, packagedDefault: Data(legacy.utf8), profile: .linux)
        guard case .packagedDefaultInvalid = wrong.load() else { Issue.record("accepted the wrong profile"); return }
    }

    @Test func pointerActionsNeedAnExplicitBooleanAndNeverFollowALink() throws {
        let place = try Place()
        let choice = LinuxPointerActionsStore(root: place.root)
        let path = place.paths.directory + "/pointer-actions.json"
        #expect(!choice.savedOn)
        for invalid in ["", "1", "\"true\"", "true 1", "{\"enabled\":true}", String(repeating: " ", count: 33) + "true"] {
            try place.put(invalid, at: path)
            #expect(!choice.savedOn)
        }
        try place.put("old layout", at: place.paths.configurationFile)
        #expect(choice.save(true))
        #expect(LinuxPointerActionsStore(root: place.root).savedOn)
        #expect(choice.save(false))
        #expect(!choice.savedOn)
        #expect(place.text(place.paths.configurationFile) == "old layout")
        try place.manager.removeItem(atPath: path)
        let outside = place.root + "/outside"
        try place.put("true", at: outside)
        try place.manager.createSymbolicLink(atPath: path, withDestinationPath: outside)
        #expect(!choice.savedOn)
        #expect(!choice.save(false))
        #expect(place.text(outside) == "true")
        #expect(!LinuxPointerActionsStore(root: nil).save(true))
    }

    @Test func guidanceRemembersBothChoicesSeparatelyFromOutput() throws {
        let place = try Place()
        #expect(LinuxGuidanceSettings.load(root: place.root).mode == .guided)
        let settings = LinuxGuidanceSettings(enabled: false, automaticMove: false)
        #expect(settings.save(root: place.root))
        #expect(LinuxGuidanceSettings.load(root: place.root) == settings)
        #expect(!LinuxPointerActionsStore(root: place.root).savedOn)
        #expect(LinuxPointerActionsStore(root: place.root).save(true))
        #expect(LinuxGuidanceSettings.load(root: place.root).mode == .exactGrid)
    }

    @Test func settingsReviewIsPrivateUntilAnExplicitSaveAndPreservesOtherFields() throws {
        let place = try Place(), defaults = try Data(contentsOf: AppRig.packagedDefault)
        let editor = try LinuxSettingsEditor(root: place.root, packaged: defaults)
        let path = place.paths.configurationFile
        let theme = try editor.review(Data(#"{"appearance.backdrop.masterOpacity":0.86,"freeMode.autoOffSeconds":25}"#.utf8))
        #expect(theme.masterOpacity == 0.86 && place.text(path) == nil)
        try editor.applyReviewed()
        #expect(throws: LinuxSettingsError.noReview) { try editor.applyReviewed() }
        let first = try Data(contentsOf: URL(fileURLWithPath: path))
        let before = try #require(JSONSerialization.jsonObject(with: first) as? [String: Any])
        #expect((before["freeMode"] as? [String: Any])?["autoOffSeconds"] as? Int == 25)
        #expect((before["dragControl"] as? [String: Any])?["key"] as? String == "U")
        #expect(!LinuxPointerActionsStore(root: place.root).savedOn)
        try editor.review(Data(#"{"dragControl":null}"#.utf8))
        try editor.applyReviewed()
        let backups = try place.manager.contentsOfDirectory(atPath: place.paths.backupsDirectory)
        #expect(backups.count == 1)
        #expect(try Data(contentsOf: URL(fileURLWithPath: place.paths.backupsDirectory + "/" + backups[0])) == first)
        let after = try #require(JSONSerialization.jsonObject(with: editor.document) as? [String: Any])
        #expect(after["dragControl"] == nil)
    }

    @Test func savedNudgeControlsAdjustThePreviewBeforeOneClickOnRelease() throws {
        let place = try Place()
        let editor = try LinuxSettingsEditor(root: place.root, packaged: Data(contentsOf: AppRig.packagedDefault))
        for invalid in [#"{"grid.finalKeyHoldMilliseconds":99}"#, #"{"grid.finalKeyHoldMilliseconds":1001}"#,
                        #"{"grid.enableWASDWhileHoldingSpace":1}"#] {
            #expect(throws: LinuxSettingsError.conflict) { try editor.review(Data(invalid.utf8)) }
            #expect(throws: LinuxSettingsError.noReview) { try editor.applyReviewed() }
        }
        try editor.review(Data(#"""
        {"pointer.nudgeStepLogicalUnits":5,"grid.finalKeyHoldMilliseconds":100,"grid.enableWASDWhileHoldingSpace":true}
        """#.utf8))
        try editor.applyReviewed()
        let layout = try Data(contentsOf: URL(fileURLWithPath: place.paths.configurationFile))
        let arrowRight: UInt16 = 106
        func click(finalGridKey: Bool, nudge: UInt16?) throws -> DesktopPoint {
            let app = try AppRig(customConfiguration: layout)
            try #require(app.openGrid())
            app.tap(Key.a)
            app.tap(Key.s)
            let held = finalGridKey ? Key.d : Key.space
            app.edge(held, true)
            usleep(160_000)
            if let nudge { app.tap(nudge) }
            #expect(app.mouse.clicks == 0)
            app.edge(held, false)
            try #require(app.eventually { app.mouse.sent.suffix(2) == ["down", "up"] })
            #expect(app.mouse.clicks == 1)
            // On this 1× display the containing pixel is the integer below
            // the sample. A tick near its center may round either way.
            let sample = app.mouse.lastMove
            #expect(app.mouse.position == DesktopPoint(x: sample.x.rounded(), y: sample.y.rounded()))
            return DesktopPoint(x: sample.x.rounded(.down), y: sample.y.rounded(.down))
        }
        let original = try click(finalGridKey: false, nudge: nil)
        let adjusted = DesktopPoint(x: original.x + 5, y: original.y)
        let arrow = try click(finalGridKey: false, nudge: arrowRight)
        let letter = try click(finalGridKey: false, nudge: Key.d)
        #expect(arrow == adjusted)
        #expect(letter == adjusted)
        let grid = try click(finalGridKey: true, nudge: nil)
        let finalArrow = try click(finalGridKey: true, nudge: arrowRight)
        let expected = DesktopPoint(x: grid.x + 5, y: grid.y)
        #expect(finalArrow == expected)
    }

    @Test func turningOffGlowSurvivesSaveAndChangesTheNextRealDrawList() throws {
        let place = try Place()
        let editor = try LinuxSettingsEditor(root: place.root, packaged: Data(contentsOf: AppRig.packagedDefault))
        let draft = try editor.reviewAppearance(Data(#"{"appearance.grid.rainbowEdgeGlow":false}"#.utf8))
        #expect(draft.standard.edgeGlow == nil && draft.highContrast.edgeGlow == nil)
        try editor.applyReviewed()
        let app = try AppRig(customConfiguration: Data(contentsOf: URL(fileURLWithPath: place.paths.configurationFile)))
        try #require(app.openGrid())
        #expect(!app.drawing.isEmpty)
        #expect(!app.drawing.contains { if case .edgeGlow = $0 { true } else { false } })
        app.tap(Key.esc)
    }

    @Test(arguments: OverlayAppearanceBaseColorway.allCases)
    func macColorwaysCompileAndSaveBothPalettes(_ palette: OverlayAppearanceBaseColorway) throws {
        let place = try Place()
        let defaults = try Data(contentsOf: AppRig.packagedDefault)
        let editor = try LinuxSettingsEditor(root: place.root, packaged: defaults)
        var patch: [String: Any] = palette.linuxSettingsPatch
        patch["appearance.backdrop.masterOpacity"] = 0.75
        patch["appearance.text.fontSize"] = 18
        let draft = try editor.reviewAppearance(JSONSerialization.data(withJSONObject: patch))
        #expect(!draft.standard.isHighContrast && draft.highContrast.isHighContrast)
        #expect(draft.standard.masterOpacity == 0.75 && draft.standard.fontSize == 18)
        #expect(WindowsDrawColor(hex: draft.standard.primaryText) == WindowsDrawColor(hex: palette.standardColors.labels))
        #expect(WindowsDrawColor(hex: draft.highContrast.primaryText) == WindowsDrawColor(hex: palette.highContrastColors.labels))
        #expect(place.text(place.paths.configurationFile) == nil)
        try editor.applyReviewed()
        let reopened = try LinuxSettingsEditor(root: place.root, packaged: defaults)
        #expect(reopened.document == editor.document)
        let again = try reopened.reviewAppearance(Data("{}".utf8))
        #expect(again.standard == draft.standard && again.highContrast == draft.highContrast)
        let document = try #require(JSONSerialization.jsonObject(with: editor.document) as? [String: Any])
        for (key, value) in palette.linuxSettingsPatch {
            var field: Any? = document
            for part in key.split(separator: ".") { field = (field as? [String: Any])?[String(part)] }
            #expect(field as? String == value)
        }
        let old = try #require(JSONSerialization.jsonObject(with: defaults) as? NSDictionary)
        for name in ["activation", "quickActivation", "freeMode", "pointer", "grid", "inOverlayActions"] {
            #expect((document[name] as? NSDictionary) == (old[name] as? NSDictionary))
        }
        #expect(!LinuxPointerActionsStore(root: place.root).savedOn)
    }

    @Test(arguments: GridOpeningStyle.allCases)
    func gridOpeningUsesTheReviewedDraftAndHonorsInstantAnimations(_ style: GridOpeningStyle) throws {
        let place = try Place()
        let editor = try LinuxSettingsEditor(root: place.root, packaged: Data(contentsOf: AppRig.packagedDefault))
        let patch = try JSONSerialization.data(withJSONObject: ["appearance.motion.gridOpeningStyle": style.rawValue])
        let theme = try editor.review(patch)
        #expect(theme.gridOpeningStyle == style)
        #expect(theme.entranceMilliseconds == (style == .current ? 600 : 700))
        try editor.applyReviewed()
        func check(_ appearance: SystemAppearance, animates: Bool) throws {
            let app = try AppRig(customConfiguration: editor.document, systemAppearance: appearance)
            try #require(app.openGrid())
            let hasOpening = app.drawing.contains { if case .gridOpening = $0 { true } else { false } }
            #expect(hasOpening == animates)
            if animates {
                guard case .gridOpening(let field, let columns, let rows, let stored, let duration, let scale, let expansion)
                        = app.drawing.last else { Issue.record("missing grid opening"); return }
                #expect(field.width > 0 && field.height > 0 && columns == 16 && rows == 16)
                #expect(stored == style && duration == theme.entranceMilliseconds)
                #expect(scale == theme.entranceGridStartScale)
                if style == .current {
                    let projection = try #require(expansion)
                    #expect(projection.labels.count == 16 * 16 * 3)
                    #expect(projection.lines.upperBound == projection.labels.lowerBound)
                    #expect(projection.depthFraction == theme.entranceGridDepth?.depthFraction)
                    #expect(projection.perspectiveFraction == theme.entranceGridDepth?.perspectiveFraction)
                } else {
                    #expect(expansion == nil)
                }
            }
            let count = app.drawing.count
            app.tap(Key.a)
            #expect(app.eventually { !app.drawing.isEmpty && app.drawing.count != count })
            #expect(!app.drawing.contains { if case .gridOpening = $0 { true } else { false } })
            let markers = app.drawing.compactMap { command -> WindowsSelectionFeedback? in
                if case .selectionFeedback(let feedback) = command { return feedback }
                return nil
            }
            #expect(markers.count == (animates ? 1 : 0))
            if let marker = markers.first {
                #expect(marker.transitionMilliseconds == 80 && marker.pulseMilliseconds == 200)
                #expect(marker.restingOpacity == 0.16 && marker.peakOpacity == 0.42)
                #expect(marker.blur > 0 && marker.rect.height < marker.clip.height)
            }
            app.tap(Key.esc)
        }
        try check(.init(), animates: true)
        let instant = LinuxDesktopAppearance.appearance(kdeglobals: "[KDE]\nAnimationDurationFactor=0")
        try check(instant, animates: false)
        let off = try editor.review(Data(#"{"appearance.motion.uiAnimations":false}"#.utf8))
        #expect(off.entranceMilliseconds == 0)
        try editor.applyReviewed()
        try check(.init(), animates: false)
    }

    @Test func aFailedReviewRevokesAnEarlierDraftAndNeverCreatesAFile() throws {
        let place = try Place()
        let editor = try LinuxSettingsEditor(root: place.root, packaged: Data(contentsOf: AppRig.packagedDefault))
        try editor.review(Data(#"{"appearance.showOnScreenHints":false}"#.utf8))
        #expect(throws: LinuxSettingsError.duplicateTap) {
            try editor.review(Data(#"{"quickActivation":{"trigger":"doubleTap","modifier":"rightControl"}}"#.utf8))
        }
        #expect(throws: LinuxSettingsError.noReview) { try editor.applyReviewed() }
        for invalid in [#"{"platformProfile":"macos"}"#, #"{"pointer-actions":true}"#,
                        #"{"appearance.text.fontSize":0}"#, #"{"grid.matrix":[["A"]]}"#,
                        #"{"dragControl":{"key":"A","gesture":"toggle"}}"#] {
            #expect(throws: LinuxSettingsError.self) { try editor.review(Data(invalid.utf8)) }
            #expect(throws: LinuxSettingsError.noReview) { try editor.applyReviewed() }
        }
        #expect(place.text(place.paths.configurationFile) == nil)
    }

    @Test func anEditedFreeModeMapControlsMotionScrollAndARealButtonPairInTheRig() throws {
        let place = try Place()
        let editor = try LinuxSettingsEditor(root: place.root, packaged: Data(contentsOf: AppRig.packagedDefault))
        let draft = #"{"freeMode.upKey":"I","freeMode.scrollDownKey":"N","freeMode.secondaryButtonKey":"O"}"#
        try editor.review(Data(draft.utf8))
        try editor.applyReviewed()
        let app = try AppRig(customConfiguration: editor.document)
        try #require(app.openGrid())
        app.tap(Key.m)
        let start = app.mouse.position
        app.edge(23, true) // I
        try #require(app.eventually(1) { app.mouse.position.y < start.y })
        app.edge(23, false)
        #expect(app.mouse.position.x == start.x)
        app.tap(49) // N
        try #require(app.eventually(1) { app.mouse.sent.contains("wheel") })
        app.edge(24, true) // O
        try #require(app.eventually(1) { app.mouse.isPressed })
        app.edge(24, false)
        try #require(app.eventually(1) { !app.mouse.isPressed && app.mouse.clicks == 1 })
        app.tap(Key.esc)
        #expect(app.eventually(1) { app.phase == .ready && app.kernel.grabbed.isEmpty })
    }

    @Test func freeModeKeyEditsRespectAllGroupsAndReservedKeys() throws {
        let place = try Place()
        let editor = try LinuxSettingsEditor(root: place.root, packaged: Data(contentsOf: AppRig.packagedDefault))
        let schema = FreeModeKeyBindings.configurationLeaves
        #expect(schema.count == 17)
        for (role, path) in zip(FreeModeKeyBindings.Role.allCases, schema) {
            let key = FreeModeKeyBindings.macOSDefault.physicalKey(for: role)
            let patch = [path.0 + "." + path.1: key]
            try editor.review(JSONSerialization.data(withJSONObject: patch))
        }
        for key in ["S", "Q", "Comma", "K", "G", "Z", "U", "Escape"] {
            let patch = ["freeMode.upKey": key]
            #expect(throws: LinuxSettingsError.self) {
                try editor.review(JSONSerialization.data(withJSONObject: patch))
            }
            #expect(throws: LinuxSettingsError.noReview) { try editor.applyReviewed() }
        }
        #expect(place.text(place.paths.configurationFile) == nil)
    }

    @Test(arguments: [true, false])
    func savingAnOldDraftKeepsTheNewerFile(_ existing: Bool) throws {
        let place = try Place(), defaults = try Data(contentsOf: AppRig.packagedDefault)
        let path = place.paths.configurationFile
        if existing { try defaults.write(to: URL(fileURLWithPath: path)) }
        let editor = try LinuxSettingsEditor(root: place.root, packaged: defaults)
        try editor.review(Data(#"{"appearance.showOnScreenHints":false}"#.utf8))
        try place.put("a different edit", at: path)
        #expect(throws: LinuxSettingsError.changed) { try editor.applyReviewed() }
        #expect(place.text(path) == "a different edit")
        #expect(!place.manager.fileExists(atPath: place.paths.backupsDirectory))
        #expect(throws: LinuxSettingsError.invalid) { try LinuxSettingsEditor(root: place.root, packaged: defaults) }
    }

    @Test func aSwappedDirectoryOrBackupLinkCannotRedirectASettingsSave() throws {
        let place = try Place(), defaults = try Data(contentsOf: AppRig.packagedDefault)
        let path = place.paths.configurationFile, other = place.root + "/other"
        try defaults.write(to: URL(fileURLWithPath: path))
        let editor = try LinuxSettingsEditor(root: place.root, packaged: defaults)
        try editor.review(Data(#"{"freeMode.easeInMilliseconds":0}"#.utf8))
        try place.manager.createDirectory(atPath: other, withIntermediateDirectories: true)
        try place.manager.createSymbolicLink(atPath: place.paths.backupsDirectory, withDestinationPath: other)
        #expect(throws: LinuxSettingsError.backup) { try editor.applyReviewed() }
        #expect(try place.manager.contentsOfDirectory(atPath: other).isEmpty)
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == defaults)
        try place.manager.moveItem(atPath: place.paths.directory, toPath: place.root + "/old")
        try place.manager.createSymbolicLink(atPath: place.paths.directory, withDestinationPath: other)
        #expect(throws: LinuxSettingsError.changed) { try editor.applyReviewed() }
        #expect(try place.manager.contentsOfDirectory(atPath: other).isEmpty)
    }

    @Test func readsAndReplacesAFile() throws {
        let place = try Place()
        try place.put("one", at: place.paths.configurationFile)
        #expect(!place.files.isReparsePoint(place.paths.directory))
        #expect(place.files.exists(place.paths.configurationFile))
        #expect(place.files.fileSize(place.paths.configurationFile) == 3)
        #expect(try place.files.readFile(place.paths.configurationFile, 10) == Data("one".utf8))
        #expect(throws: (any Error).self) { try place.files.readFile(place.paths.configurationFile, 2) }
        for text in ["first", "second"] {
            try place.files.writeReplace(place.paths.lastKnownGoodFile, Data(text.utf8))
            #expect(place.text(place.paths.lastKnownGoodFile) == text)
        }
        #expect(try place.manager.contentsOfDirectory(atPath: place.paths.directory).sorted()
            == ["config.json", "config.last-known-good.json"])
        let mode = try place.manager.attributesOfItem(atPath: place.paths.lastKnownGoodFile)[.posixPermissions]
        #expect(mode as? Int == 0o600)
    }

    @Test func makesTheFolderWhenItWrites() throws {
        let place = try Place()
        try place.manager.removeItem(atPath: place.root)
        #expect(!place.files.isReparsePoint(place.paths.directory))
        #expect(!place.files.exists(place.paths.configurationFile))
        try place.files.writeReplace(place.paths.lastKnownGoodFile, Data("x".utf8))
        #expect(place.text(place.paths.lastKnownGoodFile) == "x")
    }

    /// The review's case: the folder is swapped for a link between the load
    /// and the save.
    @Test func aFolderSwappedForALinkDoesNotRedirectTheSave() throws {
        let place = try Place()
        let elsewhere = place.root + "/elsewhere", aside = place.root + "/aside"
        try place.manager.createDirectory(atPath: elsewhere, withIntermediateDirectories: false)
        try place.put("{}", at: place.paths.configurationFile)
        #expect(!place.files.isReparsePoint(place.paths.directory))
        _ = try place.files.readFile(place.paths.configurationFile, 100)
        try place.manager.moveItem(atPath: place.paths.directory, toPath: aside)
        try place.manager.createSymbolicLink(atPath: place.paths.directory, withDestinationPath: elsewhere)
        try? place.files.writeReplace(place.paths.lastKnownGoodFile, Data("x".utf8))
        #expect(try place.manager.contentsOfDirectory(atPath: elsewhere).isEmpty)
        // The next load sees the link and uses nothing behind it.
        try place.put("other", at: elsewhere + "/config.json")
        #expect(place.files.isReparsePoint(place.paths.directory))
        #expect(throws: (any Error).self) { try place.files.readFile(place.paths.configurationFile, 100) }
        #expect(throws: (any Error).self) { try place.files.writeReplace(place.paths.lastKnownGoodFile, Data()) }
        #expect(try place.manager.contentsOfDirectory(atPath: elsewhere) == ["config.json"])
    }

    @Test func linksAndPipesAreNotRead() throws {
        let place = try Place()
        try place.put("secret", at: place.root + "/target")
        try place.manager.createSymbolicLink(
            atPath: place.paths.configurationFile, withDestinationPath: place.root + "/target")
        #expect(!place.files.isReparsePoint(place.paths.directory))
        #expect(place.files.isReparsePoint(place.paths.configurationFile))
        #expect(throws: (any Error).self) { try place.files.readFile(place.paths.configurationFile, 100) }
        // Saving over a link replaces the link, not what it points to.
        try place.files.writeReplace(place.paths.configurationFile, Data("mine".utf8))
        #expect(place.text(place.root + "/target") == "secret")
        #expect(place.text(place.paths.configurationFile) == "mine")
        #expect(mkfifo(place.paths.lastKnownGoodFile, 0o600) == 0)
        #expect(throws: (any Error).self) { try place.files.readFile(place.paths.lastKnownGoodFile, 100) }
    }

    /// Made again by hand, or by a tool that replaces the whole folder.
    @Test func aNewFolderInTheSamePlaceIsUsedFromTheNextLoad() throws {
        let place = try Place()
        #expect(!place.files.isReparsePoint(place.paths.directory))
        try place.manager.removeItem(atPath: place.paths.directory)
        try place.manager.createDirectory(atPath: place.paths.directory, withIntermediateDirectories: false)
        try place.put("new", at: place.paths.configurationFile)
        #expect(place.files.exists(place.paths.configurationFile))
        #expect(!place.files.isReparsePoint(place.paths.directory))
        #expect(try place.files.readFile(place.paths.configurationFile, 100) == Data("new".utf8))
    }
}
