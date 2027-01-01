import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc

/// The folder of the running program, where the installer puts its files.
public func linuxProgramFolder() -> String? {
    guard let path = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") else { return nil }
    return (path as NSString).deletingLastPathComponent
}

/// A complete Linux profile, installed beside the program.
public func loadPackagedLinuxDefault() -> Data? {
    guard let folder = linuxProgramFolder() else { return nil }
    return try? readLinuxFile(
        folder + "/config-v1.linux.default.json", limit: WindowsConfigurationLoader.maximumBytes)
}

/// Tells when config.json changed. UI thread.
public final class LinuxConfigurationWatch {
    private let folder: String
    private var descriptor: Int32
    private var retryAt: UInt64 = .max
    private let onChange: () -> Void

    /// Creates the folder when it is missing, or nil when it cannot be watched.
    public init?(folder: String, onChange: @escaping () -> Void) {
        try? FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        self.folder = folder
        descriptor = arpino_watch_open(folder, 0)
        guard descriptor >= 0 else { return nil }
        self.onChange = onChange
    }

    deinit { if descriptor >= 0 { close(descriptor) } }

    // Inotify follows the inode. If the folder was moved, the replacement
    // needs a new watch, even if the name is already back. Never recreate a
    // folder the user removed, or poll while a working watch is installed.
    private func reconnect() {
        if descriptor >= 0 { close(descriptor) }
        descriptor = arpino_watch_open(folder, 0)
        retryAt = descriptor < 0 ? nowNanoseconds() / 1000 + 1_000_000 : .max
    }

    public func source() -> LinuxUIThread.Source {
        LinuxUIThread.Source(
            wait: { [self] in (descriptor >= 0 ? [(descriptor, Int16(POLLIN))] : [], retryAt) },
            process: { [self] in
                if descriptor < 0 {
                    guard nowNanoseconds() / 1000 >= retryAt else { return true }
                    reconnect()
                    if descriptor >= 0 { onChange() }
                    return true
                }
                while true {
                    let (names, _, result) = readWatch(descriptor)
                    if result == 0 { return true }
                    if result < 0 {
                        // An overflow can hide the loss of the folder too.
                        reconnect()
                        onChange()
                        return true
                    }
                    if WindowsConfigurationChangeFilter.shouldReload(names: names, unreadable: false) { onChange() }
                }
            },
            onBroken: {})
    }
}

/// File names from a watch, those of them that have just come, and the C
/// function's result.
func readWatch(_ descriptor: Int32) -> (names: [String], new: Set<String>, result: Int32) {
    var raw = [CChar](repeating: 0, count: 256 * 64), isNew = [Int32](repeating: 0, count: 64)
    let count = arpino_watch_read(descriptor, &raw, &isNew, 64)
    guard count > 0 else { return ([], [], count) }
    let names = (0..<Int(count)).map { index in
        String(decoding: raw[(index * 256)..<((index + 1) * 256)].prefix { $0 != 0 }.map(UInt8.init(bitPattern:)),
               as: UTF8.self)
    }
    return (names, Set(zip(names, isNew).filter { $0.1 != 0 }.map(\.0)), count)
}
