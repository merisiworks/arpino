import Foundation
import MerisiCore

/// Which folder notifications are a reason to read the configuration again.
/// The folder also holds the last-known-good copy, backups and the temporary
/// files an atomic write creates and deletes. Arpino's own write of the
/// last-known-good copy, even a failed one, must never start another reload,
/// so only a notification that names `config.json` counts (a file renamed into
/// place reports that name too), or one that lost names (overflow).
public enum WindowsConfigurationChangeFilter {
    public static let configurationFileName = "config.json"

    /// Windows file names ignore case.
    public static func isConfigurationFile(_ name: String) -> Bool {
        name.lowercased() == configurationFileName
    }

    /// `names`: every file name in one batch of notifications. `unreadable`:
    /// the batch overflowed or could not be understood, so anything may have
    /// changed.
    public static func shouldReload(names: [String], unreadable: Bool) -> Bool {
        unreadable || names.contains(where: isConfigurationFile)
    }
}

/// Where Arpino keeps its files on Windows. Built by string joining with
/// backslashes: `URL` path rules differ between hosts, and these tests also
/// run on macOS and Linux.
public struct WindowsConfigurationPaths: Sendable, Equatable {
    public let directory: String
    public let configurationFile: String
    public let lastKnownGoodFile: String
    public let backupsDirectory: String
    private let separator: String

    /// `appData` is the value of `%APPDATA%`. Returns nil when it is empty
    /// or not absolute, so a bad environment can never point the app at a
    /// relative folder.
    public init?(appData: String) {
        var root = appData.trimmingCharacters(in: .whitespaces)
        while root.count > 3, root.hasSuffix("\\") || root.hasSuffix("/") { root.removeLast() }
        guard Self.isAbsoluteWindowsPath(root) else { return nil }
        self.init(directory: root + "\\Arpino", separator: "\\")
    }

    /// The same files under another host's folder (the Linux app passes
    /// `$XDG_CONFIG_HOME/arpino` and "/"). The caller has checked the folder.
    public init(directory: String, separator: String) {
        self.directory = directory
        self.separator = separator
        configurationFile = directory + separator + "config.json"
        lastKnownGoodFile = directory + separator + "config.last-known-good.json"
        backupsDirectory = directory + separator + "backups"
    }

    /// Backup file name that sorts by time (UTC, fixed width), e.g.
    /// `backups\config.20261116T101530Z.json`.
    public func backupFile(at date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ v: Int?) -> String { String(format: "%02d", v ?? 0) }
        let stamp = String(format: "%04d", c.year ?? 0) + two(c.month) + two(c.day)
            + "T" + two(c.hour) + two(c.minute) + two(c.second) + "Z"
        return backupsDirectory + separator + "config." + stamp + ".json"
    }

    private static func isAbsoluteWindowsPath(_ path: String) -> Bool {
        let u = Array(path.unicodeScalars)
        if u.count >= 3, u[1] == ":", u[2] == "\\" || u[2] == "/",
           (u[0].value >= 65 && u[0].value <= 90) || (u[0].value >= 97 && u[0].value <= 122) {
            return true
        }
        // UNC share, e.g. \\server\share
        return u.count > 2 && u[0] == "\\" && u[1] == "\\" && u[2] != "\\"
    }
}

/// Injected file access. The native layer (W2.7) supplies real closures;
/// tests supply an in-memory fake.
public struct WindowsConfigurationFileSystem: Sendable {
    public var readFile: @Sendable (_ path: String, _ maxLength: Int) throws -> Data
    public var fileSize: @Sendable (_ path: String) -> Int64?
    public var exists: @Sendable (_ path: String) -> Bool
    public var isReparsePoint: @Sendable (_ path: String) -> Bool
    public var writeReplace: @Sendable (_ path: String, _ data: Data) throws -> Void
    public var listDirectory: @Sendable (_ path: String) -> [String]

    public init(
        readFile: @escaping @Sendable (String, Int) throws -> Data,
        fileSize: @escaping @Sendable (String) -> Int64?,
        exists: @escaping @Sendable (String) -> Bool,
        isReparsePoint: @escaping @Sendable (String) -> Bool,
        writeReplace: @escaping @Sendable (String, Data) throws -> Void,
        listDirectory: @escaping @Sendable (String) -> [String]
    ) {
        self.readFile = readFile
        self.fileSize = fileSize
        self.exists = exists
        self.isReparsePoint = isReparsePoint
        self.writeReplace = writeReplace
        self.listDirectory = listDirectory
    }
}

public enum WindowsConfigurationSource: Sendable, Equatable {
    case user
    case lastKnownGood
    case packagedDefault
}

/// Why the user file was not used; shown in the tray.
public enum WindowsConfigurationProblem: Error, Sendable, Equatable {
    case tooLarge
    case reparsePoint
    case unreadable
    case rejected([ConfigurationDiagnostic])
}

/// Bytes the caller should write to the last-known-good file.
public struct WindowsConfigurationPersistInstruction: Sendable, Equatable {
    public let path: String
    public let data: Data
}

public struct WindowsConfigurationLoadOutcome: Sendable, Equatable {
    public let configuration: NormalizedConfiguration
    public let source: WindowsConfigurationSource
    public let problem: WindowsConfigurationProblem?
    public let persistLastKnownGood: WindowsConfigurationPersistInstruction?
}

public enum WindowsConfigurationLoadResult: Sendable, Equatable {
    case running(WindowsConfigurationLoadOutcome)
    /// The shipped default did not compile: a programming error, never
    /// papered over with some other configuration.
    case packagedDefaultInvalid([ConfigurationDiagnostic])
}

public struct WindowsConfigurationLoader: Sendable {
    /// Same limit as the Mac reader (ConfigurationCandidateReader.swift:260).
    public static let maximumBytes = 65_536

    private let paths: WindowsConfigurationPaths
    private let fileSystem: WindowsConfigurationFileSystem
    private let packagedDefault: Data
    private let profile: PlatformProfile

    public init(paths: WindowsConfigurationPaths, fileSystem: WindowsConfigurationFileSystem,
                packagedDefault: Data, profile: PlatformProfile = .windows) {
        self.paths = paths
        self.fileSystem = fileSystem
        self.packagedDefault = packagedDefault
        self.profile = profile
    }

    /// Early Linux builds shipped the Windows profile. Keep those complete
    /// user and recovery documents readable without rewriting either file.
    /// The packaged default must always have the host's own profile.
    private func compileSaved(_ data: Data) -> ConfigurationCompilationResult {
        let document = ConfigurationDocument(data: data)
        let result = ConfigurationCompiler.compileCompleteDocument(document, requestedPlatform: profile)
        guard profile == .linux, result.diagnostics.first?.code == .platformProfileMismatch else { return result }
        let legacy = ConfigurationCompiler.compileCompleteWindowsDocument(document)
        return legacy.diagnostics.first?.code == .platformProfileMismatch ? result : legacy
    }

    public func load() -> WindowsConfigurationLoadResult {
        guard fileSystem.exists(paths.configurationFile) else {
            return fallback(problem: nil)
        }
        switch readUserFile() {
        case .failure(let problem):
            return fallback(problem: problem)
        case .success(let data):
            let result = compileSaved(data)
            guard let accepted = result.normalizedConfiguration else {
                return fallback(problem: .rejected(result.diagnostics))
            }
            return .running(.init(
                configuration: accepted, source: .user, problem: nil,
                persistLastKnownGood: .init(path: paths.lastKnownGoodFile, data: data)))
        }
    }

    /// Runs the persist instruction through the injected writer.
    public func persist(_ instruction: WindowsConfigurationPersistInstruction) throws {
        try fileSystem.writeReplace(instruction.path, instruction.data)
    }

    private func readUserFile() -> Result<Data, WindowsConfigurationProblem> {
        // A link anywhere on the path could point outside the user's folder.
        if fileSystem.isReparsePoint(paths.directory) || fileSystem.isReparsePoint(paths.configurationFile) {
            return .failure(.reparsePoint)
        }
        // Check the size first so an oversized file is never read into memory.
        guard let size = fileSystem.fileSize(paths.configurationFile), size >= 0 else {
            return .failure(.unreadable)
        }
        guard size <= Int64(Self.maximumBytes) else { return .failure(.tooLarge) }
        guard let data = try? fileSystem.readFile(paths.configurationFile, Self.maximumBytes) else {
            return .failure(.unreadable)
        }
        // The file can grow between the size check and the read.
        guard data.count <= Self.maximumBytes else { return .failure(.tooLarge) }
        return .success(data)
    }

    private func fallback(problem: WindowsConfigurationProblem?) -> WindowsConfigurationLoadResult {
        if problem != nil, let good = lastKnownGood() {
            return .running(.init(configuration: good, source: .lastKnownGood,
                                  problem: problem, persistLastKnownGood: nil))
        }
        let result = ConfigurationCompiler.compileCompleteDocument(
            ConfigurationDocument(data: packagedDefault), requestedPlatform: profile)
        guard let normalized = result.normalizedConfiguration else {
            return .packagedDefaultInvalid(result.diagnostics)
        }
        return .running(.init(configuration: normalized, source: .packagedDefault,
                              problem: problem, persistLastKnownGood: nil))
    }

    private func lastKnownGood() -> NormalizedConfiguration? {
        let path = paths.lastKnownGoodFile
        // The same rule as the user file: a link at the folder itself could
        // lead anywhere, so nothing is read through it.
        guard !fileSystem.isReparsePoint(paths.directory),
              fileSystem.exists(path), !fileSystem.isReparsePoint(path),
              let size = fileSystem.fileSize(path), size >= 0, size <= Int64(Self.maximumBytes),
              let data = try? fileSystem.readFile(path, Self.maximumBytes),
              data.count <= Self.maximumBytes else { return nil }
        return compileSaved(data).normalizedConfiguration
    }
}

/// Decides when to reload after directory-change notifications. Times are
/// monotonic nanoseconds from an injected clock.
public struct WindowsConfigurationReloadDebouncer: Sendable {
    /// Same quiet interval as the Mac coordinator
    /// (ConfigurationDirectoryReloadCoordinator.swift:367, 50 ms).
    public static let defaultQuietNanoseconds: UInt64 = 50_000_000

    private let quietNanoseconds: UInt64
    private var lastChange: UInt64?
    private var ownWrites: Set<String> = []

    public init(quietNanoseconds: UInt64 = defaultQuietNanoseconds) {
        self.quietNanoseconds = quietNanoseconds
    }

    /// Call before the app writes its own file; the token names that write.
    public mutating func beginOwnWrite(token: String) { ownWrites.insert(token) }

    /// Call once the write's notifications have settled.
    public mutating func endOwnWrite(token: String) { ownWrites.remove(token) }

    /// A directory-change fact. A change tagged with a token of an active own
    /// write is ignored; the write-then-replace can raise several, so the
    /// token stays active until `endOwnWrite`.
    public mutating func directoryChanged(at time: UInt64, ownWriteToken: String? = nil) {
        if let ownWriteToken, ownWrites.contains(ownWriteToken) { return }
        lastChange = time
    }

    /// When to call `poll` next, or nil when nothing is pending.
    public var nextDeadline: UInt64? { lastChange.map { $0 &+ quietNanoseconds } }

    /// True exactly once per burst, after the quiet interval has passed.
    public mutating func poll(at now: UInt64) -> Bool {
        guard let last = lastChange, now >= last, now - last >= quietNanoseconds else { return false }
        lastChange = nil
        return true
    }
}
