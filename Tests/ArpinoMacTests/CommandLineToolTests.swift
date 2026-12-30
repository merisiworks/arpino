import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// What the program inside the app prints in Terminal, and with which status it ends.
@Suite("The commands in Terminal")
struct CommandLineToolTests {
    private let folder: SettingsFolder

    init() throws { folder = try SettingsFolder() }

    private func run(_ arguments: String...) -> CommandLineTool.Output? {
        CommandLineTool.output(for: arguments, ownFile: folder.file, version: "Version 1.0.0 (1)")
    }

    @Test("Without a command the app starts, also with the arguments that macOS and Xcode pass", arguments: [
        [], ["-AppleLanguages", "(en)"], ["-NSDocumentRevisionsDebugMode", "YES"], ["-psn_0_1"],
    ])
    func noCommand(arguments: [String]) {
        #expect(CommandLineTool.output(for: arguments, ownFile: folder.file) == nil)
    }

    @Test("Through a link to the program, macOS does not find the app. So the program begins again without the link")
    func link() throws {
        let link = folder.home + "/arpino"
        try folder.write("")
        try folder.link(link, to: folder.path)
        func program(_ path: String, appID: String? = nil) -> String? {
            CommandLineTool.programBehindALink(startedAs: path, appID: appID)
        }
        let path = try #require(program(link))
        #expect(path.hasSuffix("/.config/arpino/config.json") && program(path) == nil)
        #expect(program(link, appID: "works.merisi.arpino") == nil, "the app is known, also in a folder with a link")
        #expect(program(folder.home + "/nothing") == nil)
    }

    @Test("In a terminal macOS opens the app, so that its own permissions count. A debugger keeps its process")
    func terminal() {
        func app(_ flags: Int32, in bundle: String = "/Applications/Arpino.app") -> String? {
            CommandLineTool.appToOpen(processFlags: flags, bundle: URL(filePath: bundle))
        }
        let others = P_LP64 | P_EXEC
        #expect(app(others | P_CONTROLT) == "/Applications/Arpino.app")
        #expect(app(others) == nil, "macOS has opened the app already")
        #expect(app(others | P_CONTROLT | P_TRACED) == nil && app(others | P_TRACED) == nil)
        #expect(app(others | P_CONTROLT, in: "/arpino/.build/debug") == nil, "there is no app around the program")
    }

    @Test("init makes a file that explains every key, once. A file that is there stays, also at the end of a link")
    func makingTheFile() throws {
        #expect(run("init") == .init(
            0, "\(folder.path): This is your settings file now. All settings have their defaults."))
        #expect(folder.text() == SettingsSchema.defaults && folder.mode() == 0o600)
        #expect(run("check")?.status == 0)

        let isThere = CommandLineTool.Output(0, "\(folder.path): The file is there already, so nothing has changed.")
        let target = folder.home + "/dotfiles/arpino.json"
        try FileManager.default.removeItem(atPath: folder.path)
        try folder.write("{ half", to: target)
        try folder.link(folder.path, to: target)
        #expect(run("init") == isThere && folder.text(of: target) == "{ half")
        try FileManager.default.removeItem(atPath: target)
        #expect(run("init") == .init(2, "\(folder.path): \(SettingsFileProblem.linkLeadsNowhere.sentence)"))
        #expect(chmod(folder.home, 0o500) == 0)
        try FileManager.default.removeItem(atPath: folder.path)
        #expect(chmod(folder.home + "/.config/arpino", 0o500) == 0)
        #expect(run("init") == .init(2, "\(folder.path): Arpino can't write in the folder "
            + "\(folder.home)/.config/arpino, so it can't save your settings."))
    }

    @Test("If another program makes the file at the same moment, that one stays")
    func makingTheFileAtOnce() async throws {
        try FileManager.default.createDirectory(
            atPath: folder.home + "/.config/arpino", withIntermediateDirectories: true)
        let letGo = try folder.holdWrites(), file = folder.file
        let output = Task.detached { CommandLineTool.output(for: ["init"], ownFile: file) }
        // Without this pause, the other program can be first. Then the result must be the same.
        try await Task.sleep(for: .milliseconds(50))
        try folder.write("{}")
        letGo()
        #expect(await output.value == .init(
            0, "\(folder.path): The file is there already, so nothing has changed."))
        #expect(folder.text() == "{}")
    }

    @Test("check says that the person's own file has no errors, or that there is none")
    func checkOfAGoodFile() throws {
        #expect(run("check") == .init(0, "\(folder.path): There is no file, so Arpino uses the defaults."))
        try folder.write("{}")
        #expect(run("check") == .init(0, "\(folder.path): No errors."))
        #expect(run("check", folder.path) == .init(0, "\(folder.path): No errors."))
    }

    @Test("check prints one line for each error, in a form that editors know, and ends with status 1")
    func checkOfAFileWithErrors() throws {
        try folder.write("""
            {
              "nudge": { "step": 0 },
              "actions": { "click": "Mouse" }
            }
            """)
        let output = try #require(run("check"))
        #expect(output.status == 1)
        let lines = output.text.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("\(folder.path):2:14: nudge.step: "))
        #expect(lines[1].hasPrefix("\(folder.path):3:16: actions.click: "))
        // Nobody reads thousands of lines.
        let many = (1...150).map { "\"key\($0)\": 1" }.joined(separator: ",\n")
        try folder.write("{\n\(many)\n}")
        let all = try #require(run("check")).text.split(separator: "\n")
        #expect(all.count == 101 && all.last == "\(folder.path): And 50 more.")
        // A mistake of the text has no setting.
        try folder.write("{ \"nudge\" }")
        #expect(try #require(run("check")).text.hasPrefix("\(folder.path):1:11: Expected"))
    }

    @Test("A file that cannot be read is no file with an error: the status is 2, and the name is as typed")
    func checkOfAFileThatCannotBeRead() throws {
        #expect(run("check", "no/such.json") == .init(2, "no/such.json: No such file or directory"))
        try folder.write("{}", mode: 0o666)
        #expect(run("check") == .init(2, "\(folder.path): Other users can change the settings file. "
            + "In Terminal, chmod go-w \(folder.path) stops that."))
        #expect(run("check", folder.home) == .init(2, "\(folder.home): \(SettingsFileProblem.notAFile.sentence)"))
    }

    @Test("The command that check advises works in the shell for every name, and stays on one line", arguments: [
        ("notes.json", "notes.json"), ("my notes.json", "'my notes.json'"),
        ("Pat's notes.json", #"$'Pat\'s notes.json'"#), ("a\nb.json", #"$'a\nb.json'"#),
        (#"back\slash.json"#, #"$'back\\slash.json'"#), ("bell\u{7}.json", #"$'bell\007.json'"#),
    ])
    func namesInTheShell(name: String, word: String) throws {
        let path = folder.home + "/" + name
        try folder.write("{}", to: path, mode: 0o666)
        let output = try #require(run("check", path))
        #expect(output.status == 2 && output.text.dropLast().contains("\n") == false)
        // The home folder has only ordinary characters.
        let argument = word.hasPrefix("$'") ? "$'\(folder.home)/\(word.dropFirst(2))"
            : word.hasPrefix("'") ? "'\(folder.home)/\(word.dropFirst())" : "\(folder.home)/\(word)"
        #expect(output.text.contains("In Terminal, chmod go-w \(argument) stops that."))
        let shell = try Process.run(URL(filePath: "/bin/zsh"), arguments: ["-c", "chmod go-w \(argument)"])
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0 && folder.mode(of: path) == 0o644)
    }

    @Test("The name of a folder that forbids the file stays on one line too")
    func folderThatForbidsTheFile() throws {
        let home = folder.home + "/bell\u{7}"
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        #expect(chmod(home, 0o500) == 0)
        let output = CommandLineTool.output(for: ["init"], ownFile: SettingsFile(path: home + "/config.json"))
        let name = "\(folder.home)/bell\\007"
        #expect(output == .init(2, "\(name)/config.json: "
            + "Arpino can't write in the folder \(name), so it can't save your settings."))
    }

    @Test("The advice has the whole path, because the shell reads some names in another way", arguments: ["~", "$HOME"])
    func relativeName(name: String) throws {
        let path = folder.home + "/" + name
        try folder.write("{}", to: path, mode: 0o666)
        // From the folder of this test up to the first one, and down to the file.
        let up = FileManager.default.currentDirectoryPath.split(separator: "/").map { _ in "../" }.joined()
        let output = try #require(run("check", "./" + up + path.dropFirst()))
        #expect(output.text.hasPrefix("./" + up) && output.status == 2)
        // The current folder can have a name that needs quotes.
        let advice = try #require(output.text.firstMatch(of: /In Terminal, (chmod go-w \$?'?\/.*) stops that\./)?.1)
        let shell = try Process.run(URL(filePath: "/bin/zsh"), arguments: ["-c", String(advice)])
        shell.waitUntilExit()
        #expect(shell.terminationStatus == 0 && folder.mode(of: path) == 0o644)
    }

    @Test("defaults and schema print files that can be saved as they are")
    func printedFiles() throws {
        let defaults = try #require(run("defaults")), schema = try #require(run("schema"))
        #expect(defaults.status == 0 && defaults.text == SettingsSchema.defaults)
        #expect(try SettingsDocument(defaults.text).settings == .defaults)
        #expect(schema.status == 0 && schema.text == SettingsSchema.json)
        for text in [defaults.text, schema.text] { #expect(text.hasSuffix("}\n") && !text.hasSuffix("\n\n")) }
    }

    @Test("--help names every command and fits a window of 80 columns")
    func help() throws {
        let help = try #require(run("--help"))
        #expect(help == run("-h") && help.status == 0)
        for command in ["init", "check", "defaults", "schema", "--version", "--help"] {
            #expect(help.text.contains("Arpino \(command)"))
        }
        #expect(help.text.split(separator: "\n").allSatisfy { $0.count <= 80 })
        #expect(run("--version") == .init(0, "Version 1.0.0 (1)"))
    }

    @Test("An unknown command is an error, and nothing starts", arguments: [
        ["chek"], ["--versoin"], ["-v"], ["-help"], ["check", "a", "b"], ["defaults", "now"], ["init", "a"],
        ["/tmp/config.json"],
    ])
    func unknownCommand(arguments: [String]) throws {
        let output = try #require(CommandLineTool.output(for: arguments, ownFile: folder.file))
        #expect(output == .init(
            2, "Arpino: \"\(arguments.joined(separator: " "))\" is not a command. Use Arpino --help."))
    }

    @Test("Nothing printed is an error too, so a script notices a full disk")
    func output() throws {
        let out = folder.home + "/out", errors = folder.home + "/errors"
        for path in [out, errors] { try folder.write("", to: path) }
        let closed = try #require(FileHandle(forReadingAtPath: out))
        let (open, errorsFile) = try (
            #require(FileHandle(forWritingAtPath: out)), #require(FileHandle(forWritingAtPath: errors)))
        #expect(CommandLineTool.Output(1, "text").write(to: open, errors: errorsFile) == 1)
        #expect(folder.text(of: out) == "text\n" && folder.text(of: errors) == "")
        #expect(CommandLineTool.Output(0, "text").write(to: closed, errors: errorsFile) == 2)
        #expect(folder.text(of: errors)?.hasPrefix("Arpino: ") == true)
        #expect(CommandLineTool.Output(2, "wrong").write(to: open, errors: errorsFile) == 2)
        #expect(folder.text(of: out) == "text\n" && folder.text(of: errors)?.hasSuffix("wrong\n") == true)
    }
}
