import ArpinoCore
import Foundation
import Testing
@testable import ArpinoLinuxLogic

@Suite("Mac 1.0.1 configuration on Linux")
struct LinuxProfileTests {
    @Test func defaultsAreLinuxAndTheExampleWorks() throws {
        let example = try LinuxProfile(Data(LinuxProfile.example.utf8))
        #expect(example.settings == LinuxProfile.defaults)
        #expect(example.settings.runtime.shortcuts.grid.text == "tap rightControl")
        #expect(example.settings.runtime.shortcuts.quickMode?.text == "tap rightOption")
        #expect(example.settings.values["actions.rightClick"] == "N")
        #expect(example.settings.values["shortcuts.pause"] == "control+option+shift+P")
        let schema = try #require(try JSONSerialization.jsonObject(with: Data(LinuxProfile.schema.utf8)) as? [String: Any])
        let definitions = try #require(schema["$defs"] as? [String: [String: Any]])
        let taps = try #require(definitions["tap"]?["enum"] as? [String])
        #expect(taps.count == Set(taps).count)
        #expect(taps.contains("tap rightControl") && taps.contains("tap rightCommand"))
        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        let bindings = try #require(properties["shortcuts"]?["properties"] as? [String: [String: Any]])
        #expect(bindings["grid"]?["default"] as? String == example.settings.runtime.shortcuts.grid.text)
        #expect(bindings["pause"]?["default"] as? String == "control+option+shift+P")
        let appearance = try #require(properties["appearance"]?["properties"] as? [String: [String: Any]])
        #expect(appearance["translucent"]?["default"] as? Bool == false)
        #expect(try LinuxProfile(Data(SettingsSchema.defaults.utf8)).settings == ArpinoSettings.defaults)
    }

    @Test func freshAndPartialLayoutsKeepTargetsVisibleWithoutWritingOverrides() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LinuxProfileStore(root: root.path)
        let fresh = try store.load()
        #expect(try store.read() == nil)
        let partial = try LinuxProfile(Data(#"{"appearance":{"fontSize":16}}"#.utf8))
        for profile in [fresh, partial, try LinuxProfile(Data(LinuxProfile.example.utf8))] {
            let look = profile.settings.appearance
            #expect(!look.isTranslucent && look.opacity == 0.5)
            #expect(look.standard.colors.isEmpty)
            #if os(Linux)
            #expect(look.color(of: .backdrop, in: .standard) == "#08111A40")
            #expect(look.color(of: .selection, in: .standard) == "#0E749040")
            #else
            // The portable suite also runs against the original palette on other hosts.
            #expect(look.color(of: .backdrop, in: .standard) == "#08111AB8")
            #expect(look.color(of: .selection, in: .standard) == "#0E749066")
            #endif
            #expect(look.color(of: .backdrop, in: .highContrast) == "#020617F0")
            #expect(look.color(of: .selection, in: .highContrast) == "#155E75CC")
        }
    }

    @Test func editingACommentedFileKeepsPlatformDefaults() throws {
        let bytes = Data("{ // keyboard\n \"actions\": {\"rightClick\": \"I\",},\n}".utf8)
        let source = try LinuxProfile(bytes)
        #expect(source.settings.values["shortcuts.grid"] == "tap rightControl")
        let edited = try source.document.changed(by: .values(["nudge.step": 7]))
        #expect(edited.settings.values["shortcuts.grid"] == "tap rightControl")
        #expect(edited.settings.values["actions.rightClick"] == "I")
        #expect(String(decoding: edited.data, as: UTF8.self).contains("// keyboard"))
        let explicit = try LinuxProfile(Data(#"{"shortcuts":{"grid":"tap rightCommand"}}"#.utf8))
        #expect(explicit.settings.values["shortcuts.grid"] == "tap rightCommand")
    }

    @Test func legacyProfileKeepsCustomChoicesAndDoesNotChangeDisk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let packaged = try Data(contentsOf: AppRig.packagedDefault)
        let store = try LinuxProfileStore(root: root.path, legacyDefault: packaged)
        let path = URL(fileURLWithPath: store.paths.configurationFile)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let bytes = Data(String(decoding: packaged, as: UTF8.self)
            .replacingOccurrences(of: "\"lineStep\": 3", with: "\"lineStep\": 4").utf8)
        try bytes.write(to: path)
        let loaded = try store.load()
        #expect(loaded.isLegacy)
        #expect(loaded.settings.values["freeMode.scrollLines"] == 4)
        // The earlier full profile explicitly selected the system blur.
        let legacy = try LinuxProfile(packaged, legacyDefault: packaged).settings
        #expect(legacy.appearance.isTranslucent)
        #expect(legacy.places(differingFrom: LinuxProfile.defaults) == ["appearance.translucent"])
        #expect(loaded.settings.places(differingFrom: legacy) == ["freeMode.scrollLines"])
        #expect(try Data(contentsOf: path) == bytes)

        let changed = try loaded.document.changed(by: .values(["actions.rightClick": "I"]))
        try store.save(changed, replacing: bytes)
        #expect(try store.load().settings == changed.settings)
        #expect(throws: LinuxSettingsError.changed) { try store.save(loaded.document, replacing: bytes) }
        #expect(try store.read() == changed.data)
    }

    @Test func initializationNeverOverwrites() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LinuxProfileStore(root: root.path)
        #expect(try store.read() == nil)
        try store.create()
        #expect(throws: LinuxSettingsError.exportExists) { try store.create() }
        #expect(try store.read() == Data(LinuxProfile.example.utf8))
        #expect(throws: SettingsProblems.self) { try LinuxProfile(Data(#"{"grid":{}, "grid":{}}"#.utf8)) }
        #expect(throws: (any Error).self) { try LinuxProfile(Data(#"{"platformProfile":"linux"}"#.utf8)) }
    }
}
