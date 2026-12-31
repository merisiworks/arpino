import ArpinoLinuxLogic
import Foundation

/// The offscreen Qt suite uses the production validators, view data, history
/// and on-disk writer in an empty disposable profile. No device is opened.
func settingsFixture() -> Int32 {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    func emit(_ fields: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: fields)
        try FileHandle.standardOutput.write(contentsOf: data + Data([10]))
    }
    do {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let editor = try LinuxProfileEditor(root: root.path, packaged: Data())
        try emit(editor.initialControls())
        while let request = readLine() { try emit(editor.respond(to: request)) }
        return 0
    } catch {
        report("Settings fixture", "FAILED", LinuxProfile.explanation(error))
        return 1
    }
}
