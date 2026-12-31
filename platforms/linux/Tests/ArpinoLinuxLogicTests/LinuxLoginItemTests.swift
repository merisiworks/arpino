import Foundation
import Testing
@testable import ArpinoLinuxLogic

@Suite("KDE login preference")
struct LinuxLoginItemTests {
    private final class Fixture {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let program, helper, entry, menu: URL
        var environment: [String: String]
        var editor: LinuxLoginItem { .init(environment: environment, executable: helper.path) }
        var app: LinuxLoginItem { .init(environment: environment, executable: program.path) }

        init() throws {
            let data = home.appendingPathComponent("My data")
            let root = home.appendingPathComponent("preferences")
            let filename = "works.merisi.arpino.desktop"
            menu = data.appendingPathComponent("applications/" + filename)
            program = data.appendingPathComponent("arpino/arpino")
            helper = data.appendingPathComponent("arpino/arpino-settings")
            entry = root.appendingPathComponent("autostart/" + filename)
            environment = ["HOME": home.path, "XDG_CONFIG_HOME": root.path, "XDG_DATA_HOME": data.path,
                           "XDG_CONFIG_DIRS": home.appendingPathComponent("system").path,
                           "XDG_SESSION_TYPE": "wayland", "XDG_CURRENT_DESKTOP": "KDE:Plasma",
                           "WAYLAND_DISPLAY": "test-only"]
            for file in [menu, program, helper] {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try Data("placeholder".utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            }
            try Data("Exec=\"\(program.path)\"\n".utf8).write(to: menu)
        }

        deinit { try? FileManager.default.removeItem(at: home) }
    }

    @Test func optInIsExplicitAndBoundToOneInstallationAndOneDesktop() throws {
        let f = try Fixture()
        #expect(f.editor.state == .off && !f.app.mayStartAtLogin)
        #expect(f.app.set(true) == .off)
        #expect(!FileManager.default.fileExists(atPath: f.entry.deletingLastPathComponent().path))
        try #require(f.editor.set(true) == .on)
        #expect(f.app.mayStartAtLogin && !f.editor.mayStartAtLogin)
        let bytes = try String(contentsOf: f.entry, encoding: .utf8)
        #expect(bytes.contains("\nOnlyShowIn=KDE;\nTryExec=\(f.program.path)\nExec=\"\(f.program.path)\" --at-login\n"))
        let options = f.environment
        for key in ["WAYLAND_DISPLAY", "XDG_CURRENT_DESKTOP", "XDG_SESSION_TYPE"] {
            f.environment[key] = ""
            #expect(!f.app.mayStartAtLogin)
            f.environment = options
        }
        f.environment["XDG_CURRENT_DESKTOP"] = "GNOME"
        #expect(!f.app.mayStartAtLogin)
        f.environment = options
        #expect(f.editor.set(false) == .off)
        #expect(!FileManager.default.fileExists(atPath: f.entry.path) && !f.app.mayStartAtLogin)
    }

    @Test func onlyAnInstalledCopyCanChangeThePreference() throws {
        let f = try Fixture()
        let unpacked = LinuxLoginItem(environment: f.environment, executable: f.home.path + "/build/arpino-settings")
        #expect(unpacked.set(true) == .unavailable)
        try FileManager.default.removeItem(at: f.menu)
        #expect(f.editor.set(true) == .unavailable)
        #expect(!FileManager.default.fileExists(atPath: f.entry.path))
    }

    @Test func anExternalEntryIsNeverChangedOrRemoved() throws {
        let f = try Fixture()
        try #require(f.editor.set(true) == .on)
        let edited = try Data(contentsOf: f.entry) + Data("Hidden=true\n".utf8)
        try edited.write(to: f.entry)
        #expect(f.editor.set(false) == .external && !f.app.mayStartAtLogin)
        #expect(f.editor.set(true) == .external)
        #expect(try Data(contentsOf: f.entry) == edited)
        try FileManager.default.removeItem(at: f.entry)
        try FileManager.default.createSymbolicLink(at: f.entry, withDestinationURL: f.menu)
        #expect(f.editor.set(true) == .external && f.editor.set(false) == .external)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: f.entry.path) == f.menu.path)
    }

    @Test func systemEntriesAndLinkedFoldersAreLeftAlone() throws {
        let f = try Fixture()
        let system = f.home.appendingPathComponent("system/autostart")
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        let other = system.appendingPathComponent(f.entry.lastPathComponent)
        try Data("existing".utf8).write(to: other)
        #expect(f.editor.set(true) == .external)
        try FileManager.default.removeItem(at: other)
        try FileManager.default.createDirectory(at: f.entry.deletingLastPathComponent().deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: f.entry.deletingLastPathComponent(), withDestinationURL: system)
        #expect(f.editor.set(true) == .external)
        #expect(!FileManager.default.fileExists(atPath: other.path))
    }

    @Test func desktopQuotingHasTwoLayersAndNoExtraArguments() {
        #expect(LinuxLoginItem.quoted("/a b/100%") == "\"/a b/100%%\"")
        #expect(LinuxLoginItem.quoted("/a\\b/$\"") == "\"/a\\\\\\\\b/\\\\$\\\\\"\"")
        for invalid in ["relative", "/a=b", "/a\nExec=other", "/a\r", "/a\0b"] {
            #expect(LinuxLoginItem.quoted(invalid) == nil)
        }
    }
}
