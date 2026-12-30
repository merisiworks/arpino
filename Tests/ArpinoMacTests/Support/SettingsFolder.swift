import Darwin
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// A home folder for tests of the settings file. No test touches the settings of the person who runs it.
final class SettingsFolder: @unchecked Sendable {
    let home: String
    /// The path of the settings file. At first there is neither the file nor its folder.
    let path: String

    var file: SettingsFile { SettingsFile(path: path) }

    init() throws {
        // Without links: `/var` is one, and Arpino names a file by its real path.
        guard let temporary = realpath(NSTemporaryDirectory(), nil) else { throw SettingsFileProblem.system(errno) }
        defer { free(temporary) }
        home = String(cString: temporary) + "/arpino-\(UUID().uuidString)"
        path = home + "/.config/arpino/config.json"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: false)
    }

    /// A test keeps this object until its end, and then everything is gone.
    deinit {
        // A folder that a test made read-only.
        for folder in [home, home + "/.config", home + "/.config/arpino"] { chmod(folder, 0o700) }
        try? FileManager.default.removeItem(atPath: home)
    }

    /// Writes a file as another program does, and makes its folder if there is none. Without a path, this is the
    /// settings file.
    func write(_ text: String, to path: String? = nil, mode: mode_t = 0o644) throws {
        let path = path ?? self.path
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(filePath: path))
        guard chmod(path, mode) == 0 else { throw SettingsFileProblem.system(errno) }
    }

    /// Puts a new file in the place of the settings file in one step, as most editors do.
    func replace(with text: String) throws {
        let new = path + ".new"
        try write(text, to: new)
        guard rename(new, path) == 0 else { throw SettingsFileProblem.system(errno) }
    }

    /// Arpino's next write waits, as it does while a second copy of Arpino writes. The answer ends that.
    func holdWrites() throws -> () -> Void {
        let file = (path as NSString).resolvingSymlinksInPath as NSString
        let folder = open(file.deletingLastPathComponent, O_RDONLY | O_CLOEXEC)
        guard folder >= 0, flock(folder, LOCK_EX) == 0 else { throw SettingsFileProblem.system(errno) }
        return { close(folder) }
    }

    /// Adds an entry to the access control list of a file or folder, such as "everyone allow read".
    func add(_ entry: String, to path: String) throws {
        let change = try Process.run(URL(filePath: "/bin/chmod"), arguments: ["+a", entry, path])
        change.waitUntilExit()
        guard change.terminationStatus == 0 else { throw SettingsFileProblem.system(EINVAL) }
    }

    /// Deletes the settings file, also if its access control list forbids that.
    func removeFile() throws {
        let none = acl_init(1)
        defer { acl_free(UnsafeMutableRawPointer(none)) }
        guard acl_set_file(path, ACL_TYPE_EXTENDED, none) == 0 else { throw SettingsFileProblem.system(errno) }
        try FileManager.default.removeItem(atPath: path)
    }

    /// The access control list of a file. Nil if it has none.
    func list(of path: String? = nil) -> String? {
        guard let list = acl_get_file(path ?? self.path, ACL_TYPE_EXTENDED) else { return nil }
        defer { acl_free(UnsafeMutableRawPointer(list)) }
        guard let text = acl_to_text(list, nil) else { return nil }
        defer { acl_free(text) }
        return String(cString: text)
    }

    func link(_ path: String, to target: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
    }

    /// Two folders change their names in one step, as in a deployment of dotfiles.
    func exchange(_ first: String, _ second: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(renamex_np(first, second, UInt32(RENAME_SWAP)) == 0, sourceLocation: sourceLocation)
    }

    /// Moves the settings file to a new name in the same folder, with this text, and makes a link in its place.
    func replaceWithLink(to name: String, text: String) throws {
        try write(text, to: (path as NSString).deletingLastPathComponent + "/" + name)
        try FileManager.default.removeItem(atPath: path)
        try link(path, to: name)
    }

    /// Nil if there is no such file.
    func text(of path: String? = nil) -> String? {
        FileManager.default.contents(atPath: path ?? self.path).map { String(decoding: $0, as: UTF8.self) }
    }

    func mode(of path: String? = nil) -> mode_t? {
        var status = stat()
        return lstat(path ?? self.path, &status) == 0 ? status.st_mode & 0o777 : nil
    }

    /// Everything in the home folder, so that a test can see what else was written.
    var contents: Set<String> {
        get throws { try Set(FileManager.default.subpathsOfDirectory(atPath: home)) }
    }
}

extension SettingsFile {
    /// What is wrong with the file. Nil if it can be read.
    var problem: SettingsFileProblem? {
        do throws(SettingsFileProblem) {
            _ = try read()
            return nil
        } catch {
            return error
        }
    }
}
