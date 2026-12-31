import ArpinoWindowsLogic
import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

public struct LinuxFileError: Error, Equatable, CustomStringConvertible {
    public let action: String
    public let code: Int32
    public var description: String { "\(action): \(String(cString: strerror(code)))" }
}

/// The settings folder, held open. Files in it are reached through the open
/// folder, never through its path again, so a folder swapped for a link
/// between a load and a save cannot send the save somewhere else. Links are
/// never followed, as on Windows and the Mac. Any thread.
final class LinuxConfigurationFolder: @unchecked Sendable {
    private let lock = NSLock()
    private var path: String?
    private var descriptor: Int32 = -1

    deinit { if descriptor >= 0 { close(descriptor) } }

    /// Every load begins with the question whether the folder is a link. That
    /// is when the folder is opened afresh; the rest of the load and its save
    /// stay with what was opened.
    func isLink(_ path: String) -> Bool {
        lock.withLock {
            if let pinned = self.path, path != pinned, let name = Self.name(of: path, in: pinned) {
                return status(name).map { $0.st_mode & S_IFMT == S_IFLNK } ?? false
            }
            unpin()
            self.path = path
            pin()
            var status = stat()
            return descriptor < 0 && lstat(path, &status) == 0 && status.st_mode & S_IFMT == S_IFLNK
        }
    }

    func size(_ path: String) -> Int64? {
        lock.withLock { reach(path).flatMap(status).map { Int64($0.st_size) } }
    }

    /// Asked by path: a load asks this before the folder is opened, and what is
    /// there but cannot be read must be told to the person. Nothing is read.
    func exists(_ path: String) -> Bool {
        var status = stat()
        return lstat(path, &status) == 0
    }

    func read(_ path: String, limit: Int) throws -> Data {
        try lock.withLock {
            guard let name = reach(path) else { throw LinuxFileError(action: "Opening \(path)", code: ENOENT) }
            return try Self.readRegularFile(name, in: descriptor, limit: limit)
        }
    }

    func names(_ path: String) -> [String] {
        lock.withLock {
            guard self.path == path, descriptor >= 0 else { return [] }
            return (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd/\(descriptor)")) ?? []
        }
    }

    /// Export to an existing, user-owned directory. Pin it before comparing
    /// it with the live directory so an alias of that folder is refused too.
    static func export(_ data: Data, to destination: String, avoiding live: String) throws {
        let parent = (destination as NSString).deletingLastPathComponent
        guard destination.hasPrefix("/"), !destination.utf8.contains(0),
              destination.lowercased().hasSuffix(".json"), name(of: destination, in: parent) != nil
        else { throw LinuxSettingsError.exportFolder }
        let output = LinuxConfigurationFolder()
        output.path = parent
        output.pin()
        var opened = stat(), settings = stat()
        guard output.descriptor >= 0, fstat(output.descriptor, &opened) == 0 else {
            throw LinuxSettingsError.exportFolder
        }
        // Exporting the defaults may be the first operation on this account.
        // A missing settings folder has no alias to exclude. Keep refusing
        // links, inaccessible folders and every other lookup failure.
        if lstat(live, &settings) == 0 {
            guard settings.st_mode & S_IFMT == S_IFDIR,
                  opened.st_dev != settings.st_dev || opened.st_ino != settings.st_ino
            else { throw LinuxSettingsError.exportFolder }
        } else if errno != ENOENT {
            throw LinuxSettingsError.exportFolder
        }
        guard !output.exists(destination) else { throw LinuxSettingsError.exportExists }
        // The first-save path publishes with linkat, so even a file created
        // after the above check cannot be overwritten.
        do {
            try output.replace(destination, with: data, revision: .reviewed(nil, backup: false))
        } catch {
            throw output.exists(destination) ? LinuxSettingsError.exportExists : .write
        }
        guard (try? output.requireCurrentFolder()) != nil,
              (try? output.read(destination, limit: data.count)) == data else { throw LinuxSettingsError.verify }
    }

    /// Housekeeping files are replaced unconditionally. Interactive settings
    /// carry the exact revision the person opened, including an absent file.
    enum Revision {
        case any
        case reviewed(Data?, backup: Bool = true)
    }

    func replace(_ path: String, with data: Data, revision: Revision = .any) throws {
        try lock.withLock {
            if self.path == nil { self.path = (path as NSString).deletingLastPathComponent }
            if descriptor < 0, let folder = self.path {
                try Self.makeFolder(folder)
                pin()
            }
            guard let name = reach(path) else { throw LinuxFileError(action: "Writing \(path)", code: ENOTDIR) }
            if case .reviewed = revision {
                guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw LinuxSettingsError.changed }
            }
            defer { if case .reviewed = revision { _ = flock(descriptor, LOCK_UN) } }
            let temporary = "\(name).tmp-\(getpid())-\(UInt64.random(in: 0 ... .max))"
            let file = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard file >= 0 else { throw LinuxFileError(action: "Creating \(temporary)", code: errno) }
            do {
                defer { close(file) }
                try Self.write(data, to: file)
                guard fsync(file) == 0 else { throw LinuxFileError(action: "Writing \(path)", code: errno) }
                if case .reviewed(let original, let needsBackup) = revision {
                    try requireCurrentFolder()
                    if let original {
                        try checkRevision(name, original: original)
                        if needsBackup {
                            try backup(original)
                            try requireCurrentFolder()
                            try checkRevision(name, original: original)
                        }
                    } else {
                        // A concurrent first save must never replace a file
                        // newly created in a text editor.
                        guard linkat(descriptor, temporary, descriptor, name, 0) == 0
                        else { throw LinuxSettingsError.changed }
                        unlinkat(descriptor, temporary, 0)
                        fsync(descriptor)
                        return
                    }
                }
                guard renameat(descriptor, temporary, descriptor, name) == 0
                else { throw LinuxFileError(action: "Writing \(path)", code: errno) }
            } catch {
                unlinkat(descriptor, temporary, 0)
                throw error
            }
            fsync(descriptor)
        }
    }

    /// Retire only an exact, previously reviewed entry in the same folder.
    /// In particular, turning off login must leave a replacement alone.
    func remove(_ path: String, reviewed data: Data) throws {
        try lock.withLock {
            guard let name = reach(path), flock(descriptor, LOCK_EX | LOCK_NB) == 0
            else { throw LinuxSettingsError.changed }
            defer { _ = flock(descriptor, LOCK_UN) }
            try requireCurrentFolder()
            try checkRevision(name, original: data)
            guard unlinkat(descriptor, name, 0) == 0 else { throw LinuxSettingsError.write }
            fsync(descriptor)
        }
    }

    // MARK: Under the lock

    private func requireCurrentFolder() throws {
        var held = stat(), current = stat()
        guard let path, fstat(descriptor, &held) == 0, lstat(path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino
        else { throw LinuxSettingsError.changed }
    }

    private func checkRevision(_ name: String, original: Data) throws {
        guard (try? Self.readRegularFile(name, in: descriptor, limit: original.count)) == original
        else { throw LinuxSettingsError.changed }
    }

    private func backup(_ original: Data) throws {
        guard mkdirat(descriptor, "backups", 0o700) == 0 || errno == EEXIST else { throw LinuxSettingsError.backup }
        let directory = openat(descriptor, "backups", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw LinuxSettingsError.backup }
        defer { close(directory) }
        var owner = stat()
        guard fstat(directory, &owner) == 0, owner.st_uid == geteuid() else { throw LinuxSettingsError.backup }
        let name = "config.\(Int(Date().timeIntervalSince1970)).\(UUID().uuidString).json"
        let file = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw LinuxSettingsError.backup }
        defer { close(file) }
        do {
            try Self.write(original, to: file)
            guard fsync(file) == 0, fsync(directory) == 0 else { throw LinuxSettingsError.backup }
        } catch {
            unlinkat(directory, name, 0)
            throw LinuxSettingsError.backup
        }
    }

    private func unpin() {
        if descriptor >= 0 { close(descriptor) }
        descriptor = -1
    }

    /// Opens the folder itself, not what a link in its place points to, and
    /// keeps it only if it belongs to this person.
    private func pin() {
        guard let path else { return }
        let folder = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return }
        var status = stat()
        guard fstat(folder, &status) == 0, status.st_uid == geteuid() else {
            close(folder)
            return
        }
        descriptor = folder
    }

    /// The file's name inside the open folder, or nil when it is not there.
    private func reach(_ path: String) -> String? {
        guard descriptor >= 0, let folder = self.path else { return nil }
        return Self.name(of: path, in: folder)
    }

    private func status(_ name: String) -> stat? {
        var status = stat()
        return descriptor >= 0 && fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0 ? status : nil
    }

    private static func name(of path: String, in folder: String) -> String? {
        guard path.hasPrefix(folder + "/") else { return nil }
        let name = String(path.dropFirst(folder.count + 1))
        return name.isEmpty || name == "." || name == ".." || name.contains("/") ? nil : name
    }

    /// The folder of the settings folder may be a link: that is how people
    /// keep their settings elsewhere on purpose.
    private static func makeFolder(_ path: String) throws {
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard mkdir(path, 0o700) == 0 || errno == EEXIST
        else { throw LinuxFileError(action: "Creating \(path)", code: errno) }
    }

    private static func write(_ data: Data, to file: Int32) throws {
        var done = 0
        while done < data.count {
            let wrote = data.withUnsafeBytes {
                #if canImport(Glibc)
                Glibc.write(file, $0.baseAddress! + done, data.count - done)
                #else
                Darwin.write(file, $0.baseAddress! + done, data.count - done)
                #endif
            }
            if wrote < 0 {
                if errno == EINTR { continue }
                throw LinuxFileError(action: "Writing", code: errno)
            }
            done += wrote
        }
    }

    static func readRegularFile(_ name: String, in folder: Int32, limit: Int,
                                accepting: (stat) -> Bool = { _ in true }) throws -> Data {
        func failure(_ code: Int32) -> LinuxFileError { LinuxFileError(action: "Reading \(name)", code: code) }
        // Not blocking: a pipe put in the file's place must not hang the app.
        let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw failure(errno) }
        defer { close(file) }
        var status = stat()
        guard fstat(file, &status) == 0 else { throw failure(errno) }
        guard status.st_mode & S_IFMT == S_IFREG, accepting(status) else { throw failure(EINVAL) }
        guard status.st_size <= limit else { throw failure(EFBIG) }
        var bytes = [UInt8](repeating: 0, count: limit + 1)
        var count = 0
        while count <= limit {
            let got = bytes.withUnsafeMutableBytes {
                #if canImport(Glibc)
                Glibc.read(file, $0.baseAddress! + count, limit + 1 - count)
                #else
                Darwin.read(file, $0.baseAddress! + count, limit + 1 - count)
                #endif
            }
            if got < 0 {
                if errno == EINTR { continue }
                throw failure(errno)
            }
            if got == 0 { return Data(bytes.prefix(count)) }
            count += got
        }
        throw failure(EFBIG)  // it grew while being read
    }
}

/// The file calls the shared configuration loader needs.
public func makeLinuxConfigurationFileSystem() -> WindowsConfigurationFileSystem {
    let folder = LinuxConfigurationFolder()
    return WindowsConfigurationFileSystem(
        readFile: { try folder.read($0, limit: $1) },
        fileSize: { folder.size($0) },
        exists: { folder.exists($0) },
        isReparsePoint: { folder.isLink($0) },
        writeReplace: { try folder.replace($0, with: $1) },
        listDirectory: { folder.names($0) })
}

/// A file of any place that is not a link itself, for what Arpino only reads.
public func readLinuxFile(_ path: String, limit: Int) throws -> Data {
    try LinuxConfigurationFolder.readRegularFile(path, in: AT_FDCWD, limit: limit)
}
