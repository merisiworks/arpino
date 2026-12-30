import ArpinoCore
import Darwin
import Foundation

/// The settings file on the disk. People keep it with their dotfiles, so Arpino follows links and never replaces one.
public struct SettingsFile: Sendable {
    /// What a read has found. A write replaces only this.
    struct Version: Equatable, Sendable {
        /// Nil if there is no file.
        let contents: Contents?
        /// Where the file is, or would be, after all links.
        let target: String
        /// Why Arpino cannot write it. Nil if it can.
        let lock: SettingsFileProblem?

        var bytes: Data? { contents?.bytes }
    }

    /// `~/.config/arpino/config.json`.
    public static let own = SettingsFile(
        path: FileManager.default.homeDirectoryForCurrentUser.path + "/.config/arpino/config.json")

    public let path: String

    /// The path must begin with a slash.
    public init(path: String) { self.path = path }

    // MARK: - Reading

    /// Reads the file, and checks that no other user can have written it.
    func read() throws(SettingsFileProblem) -> Version {
        let place = try withoutLinks()
        // Each write puts a new file in the place of the old one, so the folder must be writable too.
        let folder = place.nearestFolder
        var lock = access(folder, W_OK) == 0 ? nil : SettingsFileProblem.folderIsReadOnly(folder)
        guard place.exists else { return Version(contents: nil, target: place.path, lock: lock) }
        let contents = try Self.contents(of: place.path)
        guard contents.owner == geteuid() || contents.owner == 0 else { throw .belongsToAnotherUser }
        guard contents.mode & (S_IWGRP | S_IWOTH) == 0 else { throw .othersCanWrite }
        guard !contents.listLetsOthersWrite else { throw .listLetsOthersWrite }
        // A list can also say that nobody may delete the file. Then nothing can take its place.
        if access(place.path, contents.list == nil ? W_OK : _WRITE_OK | _DELETE_OK) != 0 { lock = .readOnly }
        return Version(contents: contents, target: place.path, lock: lock)
    }

    struct Contents: Equatable {
        let bytes: Data
        let owner: uid_t
        let mode: mode_t
        /// The access control list, if the file has one. The mode says nothing about it.
        let list: Data?
        let listLetsOthersWrite: Bool
    }

    /// The contents of any settings file, also of one that a person wants to import. A pipe or a device is refused
    /// before anything is read from it.
    static func contents(of path: String, flags: Int32 = 0) throws(SettingsFileProblem) -> Contents {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | flags)
        guard descriptor >= 0 else { throw .system(errno) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw .system(errno) }
        guard status.st_mode & S_IFMT == S_IFREG else { throw .notAFile }
        // One byte more than allowed is enough to know.
        let limit = SettingsDocument.maximumBytes + 1
        var bytes = Data()
        do {
            while bytes.count < limit, let more = try file.read(upToCount: limit - bytes.count), !more.isEmpty {
                bytes += more
            }
        } catch {
            throw .system(error.number)
        }
        guard bytes.count < limit else { throw .tooLarge }
        return Contents(bytes: bytes, owner: status.st_uid, mode: status.st_mode & 0o777,
                        list: AccessControlList.data(of: descriptor),
                        listLetsOthersWrite: AccessControlList.letsOthersWrite(descriptor))
    }

    // MARK: - Writing

    /// Puts a new file in the place of this version in one step, so there is a complete file at every moment. False if
    /// another program has changed the file since then. In that case, its file stays.
    ///
    /// - Parameter keepCopy: Runs right before that, as soon as Arpino may write and the old file is still the same. If
    ///   it fails, nothing is replaced. It can take a while, so Arpino looks at the file once more after it, and at the
    ///   copy with the name that it returns.
    func replace(
        _ version: Version, with bytes: Data, after keepCopy: () throws(SettingsFileProblem) -> String? = { nil }
    ) throws(SettingsFileProblem) -> Bool {
        if let lock = version.lock { throw lock }
        let folder = Self.folder(of: version.target)
        if version.contents == nil {
            do {
                try FileManager.default.createDirectory(
                    atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                throw .system(error.number)
            }
        }
        // Arpino writes one change at a time, also if somebody starts a second copy. Other programs do not know this
        // lock, and some network disks have none.
        let lock = open(folder, O_RDONLY | O_CLOEXEC)
        guard lock >= 0 else { throw .system(errno) }
        defer { close(lock) }
        _ = flock(lock, LOCK_EX)

        let new = "\(folder)/.config.json-\(UUID().uuidString)"
        guard try Self.create(new, with: bytes, like: version.contents) else { throw .system(EEXIST) }
        var isOwn = true
        defer { if isOwn { unlink(new) } }

        guard try read() == version else { return false }
        guard let old = version.contents else { return try Self.move(new, toFree: version.target) }
        let own = try Self.contents(of: new)
        let copy = try keepCopy()
        // By now, another folder can be at the place of the file. Or the settings file is a link to an earlier copy
        // that somebody has just removed. Then the new copy is the file itself.
        let isKept = copy.map { Self.isCopy(Self.folder(of: path) + "/" + $0, of: version) }
        guard try read() == version, isKept != false else { return false }
        isOwn = false
        return try Self.exchange(new, own, with: version.target, old)
    }

    /// Moves the first file to its place. False if another program has made one there at this very moment.
    static func move(
        _ new: String, toFree target: String,
        with command: (String, String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_EXCL)) }
    ) throws(SettingsFileProblem) -> Bool {
        if command(new, target) == 0 { return true }
        switch errno {
        case EEXIST: return false
        // Some disks do not know this command. There, the file is not complete from its first moment on, but it never
        // takes the place of another one.
        case ENOTSUP: return try create(target, with: contents(of: new).bytes)
        default: throw .system(errno)
        }
    }

    /// Exchanges the new file with the old one, and then looks at what has come out. If that is not the old file with
    /// its old rights, another program was here at this very moment. Then the files are exchanged again, so its file
    /// goes back. Everything that nobody has seen yet stays on the disk.
    ///
    /// Only a program that has opened the old file before, and writes into it after this, can lose its text.
    static func exchange(
        _ new: String, _ own: Contents, with target: String, _ old: Contents
    ) throws(SettingsFileProblem) -> Bool {
        var inPlace: Contents? = own, expected: Contents? = old
        for round in 0..<10 {
            guard renamex_np(new, target, UInt32(RENAME_SWAP)) == 0 else {
                let error = errno
                guard round == 0 else { throw .system(error) }
                // Some disks in a network cannot exchange files. There, a change of another program after the last look
                // at the file is lost.
                if error == ENOTSUP, rename(new, target) == 0 { return true }
                unlink(new)
                throw .system(error)
            }
            // Nil for something that is no file any more, such as a link.
            let found = try? contents(of: new, flags: O_NOFOLLOW)
            if found == expected {
                unlink(new)
                return round == 0
            }
            (inPlace, expected) = (found, inPlace)
        }
        throw .busy
    }

    /// Writes a new file, and waits until it is on the disk. It gets the rights of the old one. Without an old one,
    /// nobody else can change it, whatever the folder does with new files. False if something has this name already.
    static func create(
        _ path: String, with bytes: Data, like old: Contents? = nil
    ) throws(SettingsFileProblem) -> Bool {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            if errno == EEXIST { return false }
            throw .system(errno)
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            guard old.map({ AccessControlList.set($0.list, on: descriptor) })
                    ?? AccessControlList.keepOthersFromWriting(descriptor),
                  fchmod(descriptor, old?.mode ?? 0o600) == 0
            else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            try file.write(contentsOf: bytes)
            // Some disks know only the older command.
            guard fcntl(descriptor, F_BARRIERFSYNC) == 0 || fsync(descriptor) == 0
            else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } catch {
            unlink(path)
            throw .system(error.number)
        }
        return true
    }

    /// Keeps the text of the file before an import replaces it, because the person may have written it by hand. The
    /// copies of earlier imports stay too. If one of them has the same text, that is enough.
    ///
    /// - Returns: The name of the copy. It is next to the file, or next to the link to it. Nil if there is no file.
    func keepCopy(of version: Version) throws(SettingsFileProblem) -> String? {
        guard let bytes = version.bytes else { return nil }
        for number in 1...1_000 {
            let copy = path + ".before-import" + (number == 1 ? "" : "-\(number)")
            if try Self.create(copy, with: bytes) || Self.isCopy(copy, of: version) {
                return (copy as NSString).lastPathComponent
            }
        }
        throw .system(EEXIST)
    }

    /// Whether this file has the same text and is not the one that the import replaces. The settings file can be a link
    /// to an earlier copy. What counts is where the link led when Arpino read the file. By now, it can have got another
    /// goal.
    private static func isCopy(_ other: String, of version: Version) -> Bool {
        guard (try? contents(of: other, flags: O_NOFOLLOW))?.bytes == version.bytes else { return false }
        var replaced = stat(), status = stat()
        return stat(version.target, &replaced) == 0 && stat(other, &status) == 0
            && (replaced.st_dev, replaced.st_ino) != (status.st_dev, status.st_ino)
    }

    // MARK: - Around the file

    /// What Finder can show: the file, a link that leads nowhere, or the nearest folder on the way that exists.
    public var nearestItem: String {
        var item = path, status = stat()
        while lstat(item, &status) != 0 { item = Self.folder(of: item) }
        return item
    }

    /// Where a change of the file shows: in its folder, at the end of the links, and on the way to each link.
    var watchedPlaces: SettingsWatch.Places {
        let file = Self.followingLinks(path), folder = Self.followingLinks(Self.folder(of: path))
        return .init(paths: [folder.end, file.end], linkFolders: file.linkFolders)
    }

    /// A path after all links. Its last parts do not have to exist yet.
    private struct Place {
        let path: String
        let exists: Bool
        /// The folder of the path or, if that does not exist, the nearest one above it.
        let nearestFolder: String
    }

    private func withoutLinks() throws(SettingsFileProblem) -> Place {
        let end = Self.followingLinks(path).end
        var status = stat()
        if stat(path, &status) == 0 { return Place(path: end, exists: true, nearestFolder: Self.folder(of: end)) }
        guard errno == ENOENT else { throw .system(errno) }
        // It is there, but nothing is at its end. So it is a link to something that is not there.
        let nearest = nearestItem
        guard stat(nearest, &status) == 0 else { throw .linkLeadsNowhere }
        return Place(path: end, exists: false, nearestFolder: Self.followingLinks(nearest).end)
    }

    /// Goes along a path from folder to folder, and to the goal of each link. A part that does not exist stays as it
    /// is.
    private static func followingLinks(_ path: String) -> (end: String, linkFolders: [String]) {
        var way: [Substring] = [], ahead = path.split(separator: "/")[...], linkFolders: [String] = []
        while let name = ahead.popFirst() {
            let folder = "/" + way.joined(separator: "/")
            if name == ".." {
                _ = way.popLast()
            } else if linkFolders.count < Int(MAXSYMLINKS), let goal = try? FileManager.default
                .destinationOfSymbolicLink(atPath: folder + "/" + name) {
                linkFolders.append(folder)
                if goal.hasPrefix("/") { way = [] }
                ahead = goal.split(separator: "/") + ahead
            } else if name != "." {
                way.append(name)
            }
        }
        return ("/" + way.joined(separator: "/"), linkFolders)
    }

    private static func folder(of path: String) -> String { (path as NSString).deletingLastPathComponent }
}

private extension Error {
    /// What macOS said below Foundation.
    var number: Int32 {
        let errors = [self] + ((self as? CocoaError)?.underlyingErrors ?? [])
        return errors.lazy.compactMap { ($0 as? POSIXError)?.code.rawValue }.first ?? EIO
    }
}
