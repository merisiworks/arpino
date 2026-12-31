import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

/// XDG Autostart, scoped to the installed copy and a single user's KDE
/// session. Unpacked copies and installers never opt anyone in.
public struct LinuxLoginItem: Sendable {
    public enum State: Int32, Sendable {
        case unavailable = -2, external = -1, off = 0, on = 1
    }

    private static let file = "works.merisi.arpino.desktop"
    private let environment: [String: String]
    private let executable: String

    public init(environment: [String: String], executable: String) {
        self.environment = environment
        self.executable = executable
    }

    public static func current() -> Self {
        let path = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")
        return Self(environment: ProcessInfo.processInfo.environment, executable: path ?? "")
    }

    /// Check desktop type before any listener, keyboard or single-instance
    /// work. A stale entry or a copied command cannot start a different build.
    public var mayStartAtLogin: Bool {
        environment["XDG_CURRENT_DESKTOP"]?.split(separator: ":").contains("KDE") == true &&
            environment["XDG_SESSION_TYPE"] == "wayland" && environment["WAYLAND_DISPLAY"]?.isEmpty == false &&
            executable.hasSuffix("/arpino") && state == .on
    }

    public var state: State { inspect().state }

    /// The UI always displays the state read back from disk. Never adopt an
    /// entry that another program or the user provided or edited.
    public func set(_ enabled: Bool) -> State {
        let item = inspect()
        guard executable.hasSuffix("/arpino-settings"), item.state == (enabled ? .off : .on) else {
            return item.state
        }
        if enabled {
            try? item.folder.replace(item.path, with: item.data, revision: .reviewed(nil, backup: false))
        } else {
            try? item.folder.remove(item.path, reviewed: item.data)
        }
        return state
    }

    private struct Entry {
        let folder = LinuxConfigurationFolder()
        var path = ""
        var data = Data()
        var state = State.unavailable
    }

    private func inspect() -> Entry {
        var item = Entry()
        guard let root = LinuxConfigurationLocation.root(environment: environment),
              let program = installation(), let command = Self.quoted(program) else { return item }
        let folder = root + "/autostart"
        item.state = .external
        let dirs = (environment["XDG_CONFIG_DIRS"] ?? "").split(separator: ":")
            .map(String.init).filter { $0.hasPrefix("/") }
        for base in (dirs.isEmpty ? ["/etc/xdg"] : dirs) where base != root {
            var other = stat()
            guard lstat(base + "/autostart/" + Self.file, &other) < 0, errno == ENOENT else { return item }
        }
        guard !item.folder.isLink(folder) else { return item }
        var info = stat()
        if lstat(folder, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
                  info.st_mode & 0o022 == 0 else { return item }
        } else if errno != ENOENT { return item }
        item.path = folder + "/" + Self.file
        let check = program.replacingOccurrences(of: "\\", with: "\\\\")
        item.data = Data("""
            [Desktop Entry]
            Type=Application
            Name=Arpino
            Icon=works.merisi.arpino
            OnlyShowIn=KDE;
            TryExec=\(check)
            Exec=\(command) --at-login
            Terminal=false
            StartupNotify=false
            X-Arpino-LoginItem=1

            """.utf8)
        if lstat(item.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1,
                  info.st_mode & 0o022 == 0,
                  (try? item.folder.read(item.path, limit: item.data.count)) == item.data else { return item }
            item.state = .on
        } else if errno == ENOENT { item.state = .off }
        return item
    }

    private func installation() -> String? {
        let directory = (executable as NSString).deletingLastPathComponent
        let program = directory + "/arpino", helper = program + "-settings"
        guard executable == program || executable == helper else { return nil }
        let data: String, owner: uid_t
        var launchers: [(command: String, path: String)] = []
        if directory == "/usr/lib/arpino" {
            data = "/usr/share"
            owner = 0
            launchers.append(("/usr/bin/arpino", program))
        } else {
            if let path = environment["XDG_DATA_HOME"], path.hasPrefix("/") { data = path }
            else if let home = environment["HOME"], home.hasPrefix("/") { data = home + "/.local/share" }
            else { return nil }
            guard (data as NSString).appendingPathComponent("arpino") == directory else { return nil }
            owner = geteuid()
            if let command = Self.quoted(program) { launchers.append((command, program)) }
            if let home = environment["HOME"], home.hasPrefix("/") {
                let link = home + "/.local/bin/arpino"
                if let command = Self.quoted(link),
                   (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) == program {
                    launchers.append((command, link))
                }
            }
        }
        for file in [program, helper] {
            var info = stat()
            guard lstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == owner, info.st_mode & 0o022 == 0, access(file, X_OK) == 0 else { return nil }
        }
        guard let bytes = try? readLinuxFile(data + "/applications/" + Self.file, limit: 16_384),
              let menu = String(data: bytes, encoding: .utf8) else { return nil }
        let commands = menu.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("Exec=") }
        guard commands.count == 1 else { return nil }
        // systemd's XDG generator checks the binary before expanding %% and
        // can interpret a literal backslash in a filename as an escape.
        return launchers.first { commands[0] == "Exec=" + $0.command &&
            !$0.path.contains("%") && !$0.path.contains("\\") }?.path
    }

    /// A single literal executable, with desktop-entry string escaping
    /// applied after Exec quoting. Percent signs would introduce field codes.
    static func quoted(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("="),
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        var command = "\""
        for scalar in path.unicodeScalars {
            switch scalar {
            case "\\": command += "\\\\\\\\"
            case "\"", "$", "`": command += "\\\\" + String(scalar)
            case "%": command += "%%"
            default: command.unicodeScalars.append(scalar)
            }
        }
        return command + "\""
    }
}
