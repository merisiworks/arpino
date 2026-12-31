// The separate Qt event loop cannot stall the listener or its watchdog.
// This process opens no input devices and has no pointer services.
import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoSettings
import Foundation
import Glibc

private func encode(_ result: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: result) else { return "{}" }
    return String(decoding: data, as: UTF8.self)
}

private func update(_ context: UnsafeMutableRawPointer?, _ patch: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let context, let patch else { return nil }
    let editor = Unmanaged<LinuxProfileEditor>.fromOpaque(context).takeUnretainedValue()
    return strdup(encode(editor.respond(to: String(cString: patch))))
}

private func login(_ request: Int32) -> Int32 {
    let item = LinuxLoginItem.current()
    if request == 0 || request == 1 { return item.set(request == 1).rawValue }
    return item.state.rawValue
}

private func files(_ context: UnsafeMutableRawPointer?, _ operation: ArpinoFileOperation,
                   _ argument: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let context else { return nil }
    let editor = Unmanaged<LinuxProfileEditor>.fromOpaque(context).takeUnretainedValue()
    let value = argument.map { String(cString: $0) } ?? ""
    do {
        switch operation {
        case ARPINO_FILE_IMPORT, ARPINO_FILE_RESTORE:
            let review = try editor.reviewConfiguration(at: value,
                operation: operation == ARPINO_FILE_IMPORT ? .importSettings : .restore)
            return strdup(encode(["id": review.id.uuidString, "profile": review.source,
                                  "repair": review.repair, "creates": review.creates, "changes": review.changes]))
        case ARPINO_FILE_EXPORT:
            try editor.exportSavedConfiguration(to: value)
        case ARPINO_FILE_APPLY:
            guard let id = UUID(uuidString: value) else { throw LinuxSettingsError.noReview }
            try editor.applyConfigurationReview(id)
        case ARPINO_FILE_CANCEL:
            editor.cancelConfigurationReview()
        default: throw LinuxSettingsError.unsupported
        }
        return strdup(encode(["ok": true]))
    } catch { return strdup(encode(["error": LinuxProfile.explanation(error)])) }
}

private func run() throws -> Int32 {
    let root = LinuxConfigurationLocation.root(environment: ProcessInfo.processInfo.environment)
    let path = try FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")
    let defaults = try readLinuxFile((path as NSString).deletingLastPathComponent + "/config-v1.linux.default.json",
                                     limit: WindowsConfigurationLoader.maximumBytes)
    let editor = try LinuxProfileEditor(root: root, packaged: defaults)
    let context = Unmanaged.passUnretained(editor).toOpaque()
    if editor.recoveryOnly {
        return withExtendedLifetime(editor) {
            arpino_settings_run(CommandLine.argc, CommandLine.unsafeArgv, encode(["recovery": true]),
                                nil, files, context, nil)
        }
    }
    let initial = try encode(editor.initialControls())
    return withExtendedLifetime(editor) {
        arpino_settings_run(CommandLine.argc, CommandLine.unsafeArgv, initial, update, files, context, login)
    }
}

if CommandLine.arguments.dropFirst().first == "--owner-pid" {
    guard (3...4).contains(CommandLine.arguments.count), let pid = Int32(CommandLine.arguments[2]),
          arpino_settings_attach(pid) != 0 else { exit(1) }
    if CommandLine.arguments.count == 4 {
        switch CommandLine.arguments[3] {
        case "--guide": exit(arpino_guide_run(CommandLine.argc, CommandLine.unsafeArgv))
        case "--permissions": exit(arpino_permissions_run(CommandLine.argc, CommandLine.unsafeArgv))
        default: exit(1)
        }
    }
} else if CommandLine.arguments.dropFirst() == ["--permissions"] {
    exit(arpino_permissions_run(CommandLine.argc, CommandLine.unsafeArgv))
}

do { exit(try run()) }
catch {
    let message = (error as? LinuxSettingsError ?? .unreadable).rawValue
    exit(arpino_settings_run(CommandLine.argc, CommandLine.unsafeArgv, encode(["error": message]), nil, nil, nil, nil))
}
