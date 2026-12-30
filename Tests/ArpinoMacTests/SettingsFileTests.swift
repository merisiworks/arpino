import Darwin
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// The settings file on the disk: what Arpino reads, what it refuses, and what a write leaves behind.
@Suite("The settings file on the disk")
struct SettingsFileTests {
    private let folder: SettingsFolder

    init() throws { folder = try SettingsFolder() }

    // MARK: Reading

    @Test("Without a file there is nothing to read, and the first write makes the folder and the file for this person")
    func firstWrite() throws {
        let missing = try folder.file.read()
        #expect(missing.bytes == nil && missing.lock == nil && missing.target == folder.path)
        #expect(try folder.contents.isEmpty, "A read creates nothing")

        #expect(try folder.file.replace(missing, with: Data("{}".utf8)))
        #expect(folder.text() == "{}")
        #expect(folder.mode() == 0o600)
        #expect(folder.mode(of: folder.home + "/.config/arpino") == 0o700)
        #expect(try folder.contents == [".config", ".config/arpino", ".config/arpino/config.json"])
    }

    @Test("A write replaces the file in one step, keeps its mode, and leaves nothing else behind",
          arguments: [0o600, 0o644, 0o640] as [mode_t])
    func replacesTheFile(mode: mode_t) throws {
        try folder.write("old", mode: mode)
        let version = try folder.file.read()
        #expect(version.bytes == Data("old".utf8) && version.contents?.mode == mode && version.lock == nil)
        let before = try folder.contents
        #expect(try folder.file.replace(version, with: Data("new".utf8)))
        #expect(folder.text() == "new" && folder.mode() == mode)
        #expect(try folder.contents == before)
    }

    // MARK: Links, for people who keep their settings with their dotfiles

    @Test("A linked file stays a link, and Arpino writes where it leads")
    func linkedFile() throws {
        let target = folder.home + "/dotfiles/arpino.json"
        try folder.write("old", to: target)
        try folder.link(folder.path, to: "../../dotfiles/arpino.json")
        let version = try folder.file.read()
        #expect(version.target == target)
        #expect(try folder.file.replace(version, with: Data("new".utf8)))
        #expect(folder.text(of: target) == "new")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.path) == "../../dotfiles/arpino.json")
        let inDotfiles = try folder.contents.filter { $0.hasPrefix("dotfiles") }
        #expect(inDotfiles == ["dotfiles", "dotfiles/arpino.json"])
    }

    @Test("A linked folder works before it has a file, and after")
    func linkedFolder() throws {
        try FileManager.default.createDirectory(
            atPath: folder.home + "/dotfiles/arpino", withIntermediateDirectories: true)
        try folder.link(folder.home + "/.config/arpino", to: folder.home + "/dotfiles/arpino")
        let missing = try folder.file.read()
        #expect(missing.bytes == nil && missing.target == folder.home + "/dotfiles/arpino/config.json")
        #expect(try folder.file.replace(missing, with: Data("first".utf8)))
        #expect(folder.text(of: folder.home + "/dotfiles/arpino/config.json") == "first")
        #expect(try folder.file.replace(folder.file.read(), with: Data("second".utf8)))
        #expect(folder.text() == "second")
    }

    @Test("A link that leads nowhere is not the same as no file, so Arpino writes nothing there",
          arguments: ["/.config/arpino/config.json", "/.config/arpino", "/.config"])
    func danglingLink(place: String) throws {
        try folder.link(folder.home + place, to: folder.home + "/gone/away")
        #expect(folder.file.problem == .linkLeadsNowhere)
        #expect(try !folder.contents.contains("gone"))
    }

    @Test("Links that lead to each other are an error of macOS")
    func linksInACircle() throws {
        try folder.link(folder.path, to: folder.path + ".other")
        try folder.link(folder.path + ".other", to: folder.path)
        #expect(folder.file.problem == .system(ELOOP))
    }

    // MARK: What Arpino refuses

    @Test("Only an ordinary file counts, and Arpino does not wait for a pipe")
    func onlyOrdinaryFiles() throws {
        try FileManager.default.createDirectory(atPath: folder.path, withIntermediateDirectories: true)
        #expect(folder.file.problem == .notAFile)
        try FileManager.default.removeItem(atPath: folder.path)
        #expect(mkfifo(folder.path, 0o600) == 0)
        #expect(folder.file.problem == .notAFile)
    }

    @Test("A file of 64 KB is allowed, and one byte more is not")
    func size() throws {
        let limit = SettingsDocument.maximumBytes
        #expect(limit == 65_536)
        try folder.write(String(repeating: " ", count: limit))
        #expect(folder.file.problem == nil)
        try folder.write(String(repeating: " ", count: limit + 1))
        #expect(folder.file.problem == .tooLarge)
    }

    @Test("A file that other users can write is refused, because it decides what the keys do",
          arguments: [0o620, 0o602, 0o666] as [mode_t])
    func othersCanWrite(mode: mode_t) throws {
        try folder.write("{}", mode: mode)
        #expect(folder.file.problem == .othersCanWrite)
    }

    @Test("An access control list that lets others write is refused too, and any other list is fine")
    func accessControlLists() throws {
        for (entry, isRefused) in [
            ("everyone allow write", true), ("everyone allow append", true), ("group:staff allow writesecurity", true),
            ("everyone allow chown", true), ("everyone allow read", false), ("everyone deny delete", false),
            ("user:\(NSUserName()) allow write", false),
        ] {
            try folder.write("{}")
            try folder.add(entry, to: folder.path)
            #expect(folder.file.problem == (isRefused ? .listLetsOthersWrite : nil), "\(entry)")
            try folder.removeFile()
        }
    }

    @Test("A folder can let everybody write its new files, but not those of Arpino. Other rights stay", arguments: [
        ("everyone allow write,append,writesecurity,file_inherit", false), ("everyone allow read,file_inherit", true),
    ])
    func inheritedLists(entry: String, stays: Bool) throws {
        try folder.write("old")
        try folder.add(entry, to: folder.home + "/.config/arpino")
        // An ordinary new file gets the list.
        let other = folder.home + "/.config/arpino/other"
        try folder.write("{}", to: other)
        #expect(folder.list(of: other) != nil)

        // The file has no list, and a write does not change that.
        #expect(try folder.file.replace(folder.file.read(), with: Data("new".utf8)))
        #expect(folder.text() == "new" && folder.file.problem == nil && folder.list() == nil)
        #expect(try folder.file.keepCopy(of: folder.file.read()) == "config.json.before-import")
        let copy = folder.path + ".before-import"
        #expect((folder.list(of: copy) != nil) == stays && SettingsFile(path: copy).problem == nil)
        // The first file of all.
        try FileManager.default.removeItem(atPath: folder.path)
        #expect(try folder.file.replace(folder.file.read(), with: Data("first".utf8)))
        #expect(folder.file.problem == nil && (folder.list() != nil) == stays)
    }

    @Test("A write keeps the access control list of the file")
    func ownList() throws {
        try folder.write("old")
        try folder.add("group:staff allow read", to: folder.path)
        try folder.add("user:\(NSUserName()) deny execute", to: folder.path)
        let list = try #require(folder.list())
        #expect(try folder.file.replace(folder.file.read(), with: Data("new".utf8)))
        #expect(folder.text() == "new" && folder.list() == list)
    }

    @Test("A file without the right to read it is an error of macOS")
    func unreadable() throws {
        try folder.write("{}", mode: 0o200)
        #expect(folder.file.problem == .system(EACCES))
        #expect(SettingsFileProblem.system(EACCES).sentence
            == "macOS can't open or save the settings file: Permission denied.")
    }

    @Test("A file or a folder that Arpino cannot write is used, and never written. The reason names the right one",
          arguments: ["mode of the file", "list of the file", "file that stays", "mode of the folder"])
    func readOnly(what: String) throws {
        try folder.write("{}")
        let parent = folder.home + "/.config/arpino"
        switch what {
        case "mode of the file": #expect(chmod(folder.path, 0o400) == 0)
        case "list of the file": try folder.add("everyone deny write", to: folder.path)
        // Nobody may delete it, so nothing can take its place.
        case "file that stays": try folder.add("everyone deny delete", to: folder.path)
        default: #expect(chmod(parent, 0o500) == 0)
        }
        let version = try folder.file.read()
        let lock = what == "mode of the folder" ? SettingsFileProblem.folderIsReadOnly(parent) : .readOnly
        #expect(version.bytes == Data("{}".utf8) && version.lock == lock)
        #expect(throws: lock) { try folder.file.replace(version, with: Data("new".utf8)) }
        #expect(folder.text() == "{}")
        #expect(try folder.contents == [".config", ".config/arpino", ".config/arpino/config.json"])
        if what != "mode of the folder" { try folder.removeFile() }
    }

    @Test("Without a file, the nearest folder that exists must be writable")
    func readOnlyHome() throws {
        #expect(chmod(folder.home, 0o500) == 0)
        #expect(try folder.file.read().lock == .folderIsReadOnly(folder.home))
        #expect(folder.file.nearestItem == folder.home)
    }

    @Test("Finder can show the file, a link that leads nowhere, or the nearest folder")
    func nearestItem() throws {
        #expect(folder.file.nearestItem == folder.home)
        try folder.link(folder.path, to: "gone.json")
        #expect(folder.file.nearestItem == folder.path)
        try FileManager.default.removeItem(atPath: folder.path)
        #expect(folder.file.nearestItem == folder.home + "/.config/arpino")
        try folder.write("{}")
        #expect(folder.file.nearestItem == folder.path)
    }

    // MARK: Two programs at once

    @Test("A file that has changed since it was read stays as it is", arguments: [true, false])
    func changedInBetween(wasThere: Bool) throws {
        if wasThere { try folder.write("old") }
        let version = try folder.file.read()
        try folder.write("of an editor")
        let before = try folder.contents
        #expect(try !folder.file.replace(version, with: Data("new".utf8)))
        #expect(folder.text() == "of an editor")
        #expect(try folder.contents == before)
    }

    @Test("If the link leads to another file since the read, both files stay as they are")
    func linkChangedInBetween() throws {
        let files = ["first", "second"].map { "\(folder.home)/\($0).json" }
        for file in files { try folder.write("old", to: file) }
        try folder.link(folder.path, to: files[0])
        let version = try folder.file.read()
        try FileManager.default.removeItem(atPath: folder.path)
        try folder.link(folder.path, to: files[1])
        #expect(try !folder.file.replace(version, with: Data("new".utf8)))
        #expect(files.map { folder.text(of: $0) } == ["old", "old"])
    }

    @Test("If another program makes the first file at the very moment of a write, that one stays")
    func madeAtTheVeryMoment() throws {
        let new = folder.path + ".new"
        try folder.write("new", to: new)
        #expect(try SettingsFile.move(new, toFree: folder.path) && folder.text() == "new")
        try folder.write("later", to: new)
        #expect(try !SettingsFile.move(new, toFree: folder.path))
        #expect(folder.text() == "new" && folder.text(of: new) == "later")
    }

    @Test("A file that another program changes at the very moment of a write goes back to its place",
          arguments: ["another text", "read-only", "a list", "a link", "nothing"])
    func changedAtTheVeryMoment(what: String) throws {
        let new = folder.path + ".new"
        try folder.write("old")
        try folder.write("new", to: new)
        let old = try SettingsFile.contents(of: folder.path), own = try SettingsFile.contents(of: new)
        switch what {
        case "another text": try folder.write("of an editor")
        case "read-only": try folder.write("old", mode: 0o400)
        case "a list": try folder.add("everyone deny write", to: folder.path)
        // Somebody has moved the file, and made a link to it. The text is the same.
        case "a link": try folder.replaceWithLink(to: "moved.json", text: "old")
        default: break
        }
        let isChanged = what != "nothing"
        #expect(try SettingsFile.exchange(new, own, with: folder.path, old) == !isChanged)
        #expect(folder.text() == (what == "another text" ? "of an editor" : isChanged ? "old" : "new"))
        #expect(folder.text(of: new) == nil, "Nothing is left behind")
        if ["read-only", "a list"].contains(what) { #expect(try folder.file.read().lock == .readOnly) }
        if what == "a link" {
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: folder.path) == "moved.json")
        }
    }

    @Test("If another program writes twice at the very moment of a write, its last file stays")
    func changedTwiceAtTheVeryMoment() throws {
        let new = folder.path + ".new"
        try folder.write("old")
        try folder.write("new", to: new)
        let old = try SettingsFile.contents(of: folder.path), own = try SettingsFile.contents(of: new)
        try folder.write("first text of an editor")
        // It comes in the place of the new file, before that one goes back.
        try folder.write("last text of an editor", to: new)
        #expect(try !SettingsFile.exchange(new, own, with: folder.path, old))
        #expect(folder.text() == "last text of an editor" && folder.text(of: new) == nil)
    }

    @Test("When many add to the file at the same time, nothing of them is lost")
    func everybodyAdds() throws {
        try folder.write("")
        let file = folder.file, writers = 6, lines = 10
        DispatchQueue.concurrentPerform(iterations: writers) { writer in
            for line in 0..<lines {
                while let version = try? file.read(), let bytes = version.bytes,
                      (try? file.replace(version, with: bytes + Data("\(writer).\(line)\n".utf8))) != true {}
            }
        }
        let found = folder.text()?.split(separator: "\n").map(String.init) ?? []
        #expect(found.count == writers * lines)
        #expect(Set(found).count == writers * lines)
    }

    @Test("While many write, every read finds a whole file, and at the end nothing else is left")
    func manyWriters() throws {
        let sizes = (1...8).map { $0 * 5_000 }, file = folder.file
        try folder.write(String(repeating: "0", count: sizes[0]))
        let isWhole = Locked(true)
        DispatchQueue.concurrentPerform(iterations: sizes.count) { writer in
            for _ in 0..<10 {
                guard let version = try? file.read(), let bytes = version.bytes, let first = bytes.first,
                      sizes.contains(bytes.count), bytes.allSatisfy({ $0 == first })
                else { return isWhole.value = false }
                _ = try? file.replace(version, with: Data(repeating: UInt8(writer), count: sizes[writer]))
            }
        }
        #expect(isWhole.value)
        #expect(try folder.contents == [".config", ".config/arpino", ".config/arpino/config.json"])
    }

    // MARK: Around the file

    @Test("Each copy before an import has a name of its own, and goes neither over a file nor through a link")
    func copiesBeforeAnImport() throws {
        try folder.link(folder.path + ".before-import-2", to: folder.home + "/precious.txt")
        #expect(try folder.file.keepCopy(of: folder.file.read()) == nil, "There is no file yet")
        for (text, end) in [("{ broken", ""), ("{ too", "-3")] {
            try folder.write(text)
            // The person can import over the same text again.
            for _ in 1...2 {
                #expect(try folder.file.keepCopy(of: folder.file.read()) == "config.json.before-import" + end)
            }
            let path = folder.path + ".before-import" + end
            #expect(folder.text(of: path) == text && folder.mode(of: path) == 0o600)
        }
        #expect(folder.text(of: folder.path + ".before-import") == "{ broken")
        #expect(try folder.contents.count { $0.contains("before-import") } == 3)
        #expect(try !folder.contents.contains("precious.txt"))
    }

    /// The person has gone back to that copy with a link. The import will replace it.
    @Test("If the settings file is a link to an earlier copy, its text goes into a copy of its own")
    func linkToACopy() throws {
        let text = "{ // half done\n"
        try folder.write("{}")
        try folder.replaceWithLink(to: "config.json.before-import", text: text)
        #expect(try folder.file.keepCopy(of: folder.file.read()) == "config.json.before-import-2")
        #expect(folder.text(of: folder.path + ".before-import-2") == text && folder.text() == text)
    }

    /// A deployment of dotfiles changes it in the moment before the import.
    @Test("If that link gets another goal by the time of the copy, nothing is replaced, and no text is lost")
    func linkWithAnotherGoal() throws {
        let text = "{ // half done\n", copy = folder.path + ".before-import", other = folder.path + ".other"
        try folder.write("{}")
        try folder.replaceWithLink(to: "config.json.before-import", text: text)
        try folder.write("{ // of the other one\n", to: folder.home + "/other.json")
        try folder.link(other, to: folder.home + "/other.json")
        let version = try folder.file.read()
        var name: String?
        #expect(try !folder.file.replace(version, with: Data("new".utf8)) { () throws(SettingsFileProblem) in
            folder.exchange(folder.path, other)
            name = try folder.file.keepCopy(of: version)
            return name
        })
        #expect(name == "config.json.before-import-2" && folder.text(of: copy + "-2") == text)
        #expect(folder.text(of: copy) == text && folder.text() == "{ // of the other one\n")
    }

    /// What happens around the copy, although the settings file stays the same.
    enum ChangeOfTheCopy: CaseIterable {
        /// The settings file is a link to an earlier copy, and somebody removes that. So the new copy gets its name.
        case linkToARemovedCopy
        /// Another folder comes in the place of the one with the new copy. In both, the settings file is a link to the
        /// same file somewhere else.
        case otherFolder
    }

    @Test("Nothing is replaced as long as its text is not in a copy next to the settings file",
          arguments: ChangeOfTheCopy.allCases)
    func importWithoutACopy(change: ChangeOfTheCopy) throws {
        let text = "{ // half done\n", copy = folder.path + ".before-import", other = folder.home + "/other"
        try folder.write("{}")
        switch change {
        case .linkToARemovedCopy:
            try folder.replaceWithLink(to: "config.json.before-import", text: text)
            #expect(chmod(copy, 0o600) == 0)
        case .otherFolder:
            try folder.replaceWithLink(to: "../../dotfiles.json", text: text)
            try folder.link(other + "/config.json", to: folder.home + "/dotfiles.json")
            try folder.write("{ // another one\n", to: other + "/config.json.before-import")
        }
        for (isFirst, end) in [(true, ""), (false, "-2")] {
            let version = try folder.file.read(), new = Data("new".utf8)
            var name: String?
            let isReplaced = try folder.file.replace(version, with: new) { () throws(SettingsFileProblem) in
                if isFirst, change == .linkToARemovedCopy { unlink(copy) }
                name = try folder.file.keepCopy(of: version)
                if isFirst, change == .otherFolder { folder.exchange(folder.home + "/.config/arpino", other) }
                return name
            }
            #expect(isReplaced == !isFirst && folder.text() == (isFirst ? text : "new"))
            #expect(name == "config.json.before-import" + end)
        }
        #expect(folder.text(of: copy + "-2") == text)
        #expect(folder.text(of: copy) == (change == .otherFolder ? "{ // another one\n" : "new"))
    }

    /// Nobody can say then whether an equal copy was the same file.
    @Test("If the file that an import replaces is gone by the time of the copy, a copy from before is not enough")
    func missingFile() throws {
        try folder.write("{ // half done\n")
        let version = try folder.file.read()
        for _ in 1...2 { #expect(try folder.file.keepCopy(of: version) == "config.json.before-import") }
        try folder.removeFile()
        #expect(try folder.file.keepCopy(of: version) == "config.json.before-import-2")
    }

    @Test("On a disk that cannot rename a file without the risk to replace one, the first file replaces none either")
    func firstFileWithoutRename() throws {
        let new = folder.path + ".new"
        func move(_ text: String) throws -> Bool {
            try folder.write(text, to: new)
            return try SettingsFile.move(new, toFree: folder.path) { _, _ in
                errno = ENOTSUP
                return -1
            }
        }
        #expect(try move("new") && folder.text() == "new" && folder.mode() == 0o600)
        #expect(try !move("later") && folder.text() == "new")
    }

    @Test("Arpino watches the folder of the file, the real place of both, and the folders on the way to each link")
    func watchedPlaces() throws {
        let config = folder.home + "/.config", dotfiles = folder.home + "/dotfiles"
        #expect(folder.file.watchedPlaces == .init(paths: [config + "/arpino", folder.path], linkFolders: []))

        // Nothing is there yet.
        try folder.link(folder.path, to: "../../dotfiles/./arpino.json")
        #expect(folder.file.watchedPlaces
            == .init(paths: [config + "/arpino", dotfiles + "/arpino.json"], linkFolders: [config + "/arpino"]))

        try FileManager.default.removeItem(atPath: config)
        try folder.write("{}", to: dotfiles + "/config/arpino/real.json")
        try folder.link(config, to: dotfiles + "/config")
        try folder.link(folder.path, to: "real.json")
        #expect(folder.file.watchedPlaces == .init(
            paths: [dotfiles + "/config/arpino", dotfiles + "/config/arpino/real.json"],
            linkFolders: [folder.home, dotfiles + "/config/arpino"]))
        let ways = folder.file.watchedPlaces.folders, home = folder.home.split(separator: "/").count
        #expect(ways.filter(\.hasLink).map(\.path) == [folder.home, dotfiles + "/config/arpino"])
        #expect(ways.count == home + 3 && !ways.map(\.path).contains("/"), "The home folder is a part of both ways")
    }

    @Test("Another folder with the same name is another place")
    func exchangedFolder() throws {
        try folder.link(folder.home + "/.config/arpino", to: "../one")
        let places = folder.file.watchedPlaces
        #expect(folder.file.watchedPlaces == places)
        try folder.link(folder.home + "/prepared/arpino", to: "../one")
        folder.exchange(folder.home + "/.config", folder.home + "/prepared")
        #expect(folder.file.watchedPlaces != places && folder.file.watchedPlaces.paths == places.paths)
    }

    @Test("Every problem is told in full sentences")
    func sentences() throws {
        let invalid = try #require(throws: SettingsProblems.self) {
            try SettingsDocument(#"{ "nudge": { "step": 0 } }"#)
        }
        let problems: [SettingsFileProblem] = [
            .linkLeadsNowhere, .notAFile, .tooLarge, .belongsToAnotherUser, .othersCanWrite, .listLetsOthersWrite,
            .readOnly, .folderIsReadOnly("/"), .busy, .system(EIO), .invalid(invalid),
            .changeDoesNotFit([invalid.first]), .changeDoesNotFit([invalid.first], importToo: true),
            .changedBeforeImport, .changeIsLost,
        ]
        for problem in problems { #expect(problem.sentence.hasSuffix("."), "\(problem)") }
        #expect(SettingsFileProblem.invalid(invalid).sentence
            == "The settings file has an error. \(invalid.first)")
        #expect(SettingsFileProblem.tooLarge.sentence == "The settings file is larger than 64 KB.")
        #expect(SettingsFileProblem.othersCanWrite.sentence == "Other users can change the settings file. "
            + "In Terminal, chmod go-w ~/.config/arpino/config.json stops that.")
        #expect(SettingsFileProblem.folderIsReadOnly(NSHomeDirectory() + "/.config").sentence
            == "Arpino can't write in the folder ~/.config, so it can't save your settings.")
    }

    @Test("Refused changes add up. A reason that nothing can be saved replaces them, and then it stays")
    func problemsInARow() {
        func problem(_ place: SettingsPlace) -> SettingsProblem {
            SettingsProblem(at: 0, in: TextLines([]), place: place, "Another value")
        }
        let speed = problem("freeMode.speed"), step = problem("nudge.step")
        for (first, next, both) in [
            (.changeDoesNotFit([speed, step]), .changeDoesNotFit([speed]), .changeDoesNotFit([step, speed])),
            (.changeDoesNotFit([step], importToo: true), .changeDoesNotFit([speed]),
             .changeDoesNotFit([step, speed], importToo: true)),
            (.changedBeforeImport, .changedBeforeImport, .changedBeforeImport),
            (.changedBeforeImport, .readOnly, .readOnly), (.changeDoesNotFit([step]), .busy, .busy),
            (.busy, .changeDoesNotFit([step]), .busy), (.busy, .changedBeforeImport, .busy),
            (.busy, .readOnly, .readOnly),
        ] as [(SettingsFileProblem, SettingsFileProblem, SettingsFileProblem)] {
            #expect(first.followed(by: next) == both, "\(first), \(next)")
        }
    }
}
