import ArpinoCore
import ArpinoLinuxLogic
import ArpinoLinuxNative
import Foundation
import Glibc

/// These commands run before the listener, the desktop bus or any device
/// is opened. In particular 'check' is safe with an existing instance.
func configurationCommand(_ arguments: [String]) -> Int32 {
    func visible(_ text: String) -> String {
        text.unicodeScalars.map { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                String(format: "\\u%04x", scalar.value)
            default: String(scalar)
            }
        }.joined()
    }
    switch arguments {
    case ["defaults"]: say(String(LinuxProfile.example.dropLast())); return 0
    case ["schema"]: say(String(LinuxProfile.schema.dropLast())); return 0
    default: break
    }
    guard arguments == ["init"] || (arguments.first == "check" && (1...2).contains(arguments.count)) else {
        complain("usage: arpino init | defaults | schema | check [FILE]")
        return 2
    }
    var name = "config.json"
    do {
        if arguments.count == 2 {
            name = visible(arguments[1])
            let bytes = try readLinuxFile(arguments[1], limit: SettingsDocument.maximumBytes)
            _ = try LinuxProfile(bytes, legacyDefault: loadPackagedLinuxDefault())
        } else {
            let store = try LinuxProfileStore(
                root: LinuxConfigurationLocation.root(environment: ProcessInfo.processInfo.environment),
                legacyDefault: loadPackagedLinuxDefault())
            name = visible(store.paths.configurationFile)
            if arguments == ["init"] {
                guard geteuid() != 0 else { complain("Run arpino init as yourself."); return 2 }
                do {
                    try store.create()
                    say("\(name): Created a Linux settings file.")
                } catch LinuxSettingsError.exportExists {
                    say("\(name): The file is there already, so nothing has changed.")
                }
                return 0
            }
            guard let bytes = try store.read() else {
                say(try store.decode(nil).isLegacy
                    ? "\(name): Arpino uses the defaults with your saved button guidance."
                    : "\(name): There is no file, so Arpino uses the defaults.")
                return 0
            }
            _ = try store.decode(bytes)
        }
        say("\(name): No errors.")
        return 0
    } catch let problems as SettingsProblems {
        for problem in problems.all {
            let place = problem.place.map { "\($0): " } ?? ""
            complain("\(name):\(problem.line):\(problem.column): \(place)\(problem.message)")
        }
        if problems.others > 0 { complain("\(name): And \(problems.others) more.") }
        return 1
    } catch {
        complain("\(name): \(visible(LinuxProfile.explanation(error)))")
        return (error as? LinuxSettingsError) == .invalid ? 1 : 2
    }
}
