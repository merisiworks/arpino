import ArpinoCore
import Foundation

/// The commands of the program inside the app, such as `Arpino check`. They work on the settings file, print something
/// and end. The app does not open.
public enum CommandLineTool {
    public struct Output: Equatable, Sendable {
        /// 0: no error. 1: the settings file has errors. 2: the command is wrong, or the file cannot be read.
        let status: Int32
        let text: String

        init(_ status: Int32, _ text: String) {
            self.status = status
            self.text = text + "\n"
        }

        /// Writes the text for the person. Returns the status for the shell, which is 2 if that was not possible, for
        /// example because the disk is full.
        public func write(
            to output: FileHandle = .standardOutput, errors: FileHandle = .standardError
        ) -> Int32 {
            do {
                try (status == 2 ? errors : output).write(contentsOf: Data(text.utf8))
                return status
            } catch {
                try? errors.write(contentsOf: Data("Arpino: \(error.localizedDescription)\n".utf8))
                return 2
            }
        }
    }

    static let help = """
        Makes, checks and prints settings files. Without a command, the app starts.

          Arpino init          Makes ~/.config/arpino/config.json, with every key and a
                               comment for each one. A file that is there stays.
          Arpino check [FILE]  Prints the errors as FILE:LINE:COLUMN: message, and at
                               most 100 of them. Without FILE, it checks
                               ~/.config/arpino/config.json.
          Arpino defaults      Prints the file that init makes.
          Arpino schema        Prints the JSON Schema of the settings file.
          Arpino --version     Prints the version.
          Arpino --help        Prints this text.

        Exit status: 0 without an error, 1 if the file has errors, 2 if the command is
        wrong, or if a file cannot be read or written.
        """

    /// The path of this program, if it was started through a link to it, for example in a folder of the PATH. macOS
    /// does not follow the link, so it does not find the app around the program, and nobody knows its version.
    public static func programBehindALink() -> String? {
        var size = UInt32(PATH_MAX)
        let path = withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(size)) { path in
            path.baseAddress.flatMap { _NSGetExecutablePath($0, &size) == 0 ? String(cString: $0) : nil }
        }
        return path.flatMap { programBehindALink(startedAs: $0, appID: Bundle.main.bundleIdentifier) }
    }

    static func programBehindALink(startedAs path: String, appID: String?) -> String? {
        guard appID == nil, let program = realpath(path, nil) else { return nil }
        defer { free(program) }
        return strcmp(program, path) == 0 ? nil : String(cString: program)
    }

    /// The app around this program, if somebody has started the program in a terminal. macOS would then look for the
    /// permissions of the terminal, and Arpino would end together with its window. So macOS must open the app. A
    /// debugger keeps the process that it has started.
    public static func appToOpen() -> String? {
        var process = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var question = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&question, UInt32(question.count), &process, &size, nil, 0) == 0, size > 0 else { return nil }
        return appToOpen(processFlags: process.kp_proc.p_flag, bundle: Bundle.main.bundleURL)
    }

    static func appToOpen(processFlags: Int32, bundle: URL) -> String? {
        guard processFlags & (P_CONTROLT | P_TRACED) == P_CONTROLT, bundle.pathExtension == "app" else { return nil }
        return bundle.path
    }

    /// Nil if the app must start. macOS and Xcode can start it with settings, such as `-AppleLanguages (en)`.
    public static func output(
        for arguments: [String], ownFile: SettingsFile = .own, version: String = AppVersionLine.text()
    ) -> Output? {
        guard let command = arguments.first, !["-Apple", "-NS", "-psn_"].contains(where: command.hasPrefix)
        else { return nil }
        switch (command, arguments.count) {
        case ("init", 1): return make(ownFile)
        case ("check", 1): return check(ownFile, named: ownFile.path, isOwn: true)
        case ("check", 2):
            return check(SettingsFile(path: absolute(arguments[1])), named: arguments[1], isOwn: false)
        case ("defaults", 1): return Output(0, String(SettingsSchema.defaults.dropLast()))
        case ("schema", 1): return Output(0, String(SettingsSchema.json.dropLast()))
        case ("--version", 1): return Output(0, version)
        case ("--help", _), ("-h", _): return Output(0, help)
        default:
            return Output(2, "Arpino: \"\(arguments.joined(separator: " "))\" is not a command. Use Arpino --help.")
        }
    }

    private static func make(_ file: SettingsFile) -> Output {
        do throws(SettingsFileProblem) {
            let version = try file.read()
            var isNew = version.contents == nil
            // Somebody else can make the file at the same moment.
            if isNew { isNew = try file.replace(version, with: Data(SettingsSchema.defaults.utf8)) }
            return Output(0, "\(shown(file.path)): " + (isNew
                ? "This is your settings file now. All settings have their defaults."
                : "The file is there already, so nothing has changed."))
        } catch {
            return output(for: error, of: file, named: file.path)
        }
    }

    private static func check(_ file: SettingsFile, named name: String, isOwn: Bool) -> Output {
        do throws(SettingsFileProblem) {
            let version = try file.read()
            if version.bytes == nil {
                guard isOwn else { throw .system(ENOENT) }
                return Output(0, "\(shown(name)): There is no file, so Arpino uses the defaults.")
            }
            _ = try version.document()
            return Output(0, "\(shown(name)): No errors.")
        } catch {
            return output(for: error, of: file, named: name)
        }
    }

    private static func output(for problem: SettingsFileProblem, of file: SettingsFile, named name: String) -> Output {
        let name = shown(name)
        switch problem {
        case .invalid(let problems):
            let lines = problems.all.map { problem in
                let place = problem.place.map { "\($0): " } ?? ""
                return "\(name):\(problem.line):\(problem.column): \(place)\(problem.message)"
            }
            let others = problems.others == 0 ? [] : ["\(name): And \(problems.others) more."]
            return Output(1, (lines + others).joined(separator: "\n"))
        case .system(let number): return Output(2, "\(name): \(String(cString: strerror(number)))")
        // The whole path, because the shell reads a name such as "~" in another way.
        default: return Output(2, "\(name): \(shown(problem.sentence(for: shellWord(file.path))))")
        }
    }

    /// Without control characters, so that each line of the output is about one error.
    private static func shown(_ name: String) -> String {
        name.unicodeScalars.map { scalar in
            switch scalar {
            case "\n": "\\n"
            case "\t": "\\t"
            case _ where scalar.properties.generalCategory == .control: String(format: "\\%03o", scalar.value)
            default: String(scalar)
            }
        }.joined()
    }

    private static func absolute(_ path: String) -> String {
        path.hasPrefix("/") ? path : FileManager.default.currentDirectoryPath + "/" + path.trimmingPrefix("./")
    }

    /// The path as a person writes it in the shell.
    private static func shellWord(_ path: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-~+,:@%"))
        if path.unicodeScalars.allSatisfy(safe.contains) { return path }
        let escaped = shown(path.replacing("\\", with: "\\\\").replacing("'", with: "\\'"))
        return escaped == path ? "'\(path)'" : "$'\(escaped)'"
    }
}
