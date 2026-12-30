import Foundation
@testable import ArpinoMac
import Testing

/// Arpino hears of each change of the settings file, whoever makes it and however it is made.
@Suite("Watching the settings file")
struct SettingsWatchTests {
    private let folder: SettingsFolder
    private let changes = Locked(0)

    init() throws { folder = try SettingsFolder() }

    private func watch(_ file: SettingsFile? = nil) -> SettingsWatch? {
        let queue = DispatchQueue(label: "arpino.tests.watch"), places = (file ?? folder.file).watchedPlaces
        return queue.sync { SettingsWatch(places, queue: queue) { [changes] in changes.increment() } }
    }

    /// Does this, and waits until the watch has heard of it.
    private func expectAChange(
        _ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ change: () throws -> Void
    ) async rethrows {
        // Events of the step before can still arrive in two parts.
        try? await Task.sleep(for: .milliseconds(150))
        let before = changes.value
        try change()
        #expect(await eventually { changes.value > before }, "\(what)", sourceLocation: sourceLocation)
    }

    @Test("A new folder with a file, a write, a replacement and a removal each arrive")
    func everyKindOfChange() async throws {
        let watch = watch()
        #expect(watch != nil)
        try await expectAChange("the first file") { try folder.write("{}") }
        try await expectAChange("a write into the file") { try folder.write("{ }") }
        try await expectAChange("a new file in its place") { try folder.replace(with: "{  }") }
        try await expectAChange("the removal") { try FileManager.default.removeItem(atPath: folder.path) }
        try await expectAChange("a link in its place") { try folder.link(folder.path, to: "elsewhere.json") }
        withExtendedLifetime(watch) {}
    }

    @Test("A change at the end of a link arrives")
    func changeAtTheEndOfALink() async throws {
        let target = folder.home + "/dotfiles/arpino.json"
        try folder.write("{}", to: target)
        try folder.link(folder.path, to: target)
        let watch = watch()
        try await expectAChange("the file that the link leads to") { try folder.write("{ }", to: target) }
        withExtendedLifetime(watch) {}
    }

    @Test("A link that leads to another place now arrives, also if it is the folder of the file")
    func linkToAnotherPlace() async throws {
        let config = folder.home + "/.config/arpino"
        for name in ["one", "two"] { try folder.write("{}", to: folder.home + "/\(name)/config.json") }
        try folder.link(config, to: "../one")
        let watch = watch()
        try await expectAChange("another folder") {
            try folder.link(config + ".new", to: "../two")
            #expect(rename(config + ".new", config) == 0)
        }
        withExtendedLifetime(watch) {}
    }

    @Test("Another folder in the place of an old one arrives, on the way to the file and on the way to a link",
          arguments: ["/a/b", "/a"], [true, false])
    func exchangedFolder(exchanged: String, hasLink: Bool) async throws {
        let prepared = folder.home + "/prepared"
        try folder.write("{}", to: folder.home + "/dotfiles/config.json")
        for parent in [folder.home + "/a/b", prepared + (exchanged == "/a" ? "/b" : "")] {
            if hasLink {
                try folder.link(parent + "/arpino", to: folder.home + "/dotfiles")
            } else {
                try folder.write("{}", to: parent + "/arpino/config.json")
            }
        }
        let watch = watch(SettingsFile(path: folder.home + "/a/b/arpino/config.json"))
        await expectAChange("the prepared folder") { folder.exchange(folder.home + exchanged, prepared) }
        withExtendedLifetime(watch) {}
    }

    @Test("If macOS cannot watch a folder on the way, the watch says so")
    func folderThatCannotBeWatched() throws {
        try folder.write("{}", to: folder.home + "/dotfiles/config.json")
        try folder.link(folder.home + "/.config/arpino", to: "../dotfiles")
        #expect(watch()?.isComplete == true)
        // A person can go through this folder, but not look into it.
        #expect(chmod(folder.home + "/.config", 0o300) == 0)
        #expect(watch()?.isComplete == false && folder.file.problem == nil)
    }

    @Test("A file that appears at the end of a link arrives")
    func goalThatAppears() async throws {
        let target = folder.home + "/dotfiles/arpino.json"
        try folder.link(folder.path, to: target)
        let watch = watch()
        try await expectAChange("the file that the link leads to") { try folder.write("{}", to: target) }
        withExtendedLifetime(watch) {}
    }

    @Test("Other files in the home folder wake nobody, and a watch that is gone hears nothing")
    func otherFiles() async throws {
        try folder.write("{}")
        var watch = watch()
        try await expectAChange("a write") { try folder.write("{ }") }
        try? await Task.sleep(for: .milliseconds(150))
        let before = changes.value
        try folder.write("something", to: folder.home + "/notes.txt")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(changes.value == before)

        watch = nil
        try folder.write("{  }")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(changes.value == before && watch == nil)
    }
}
