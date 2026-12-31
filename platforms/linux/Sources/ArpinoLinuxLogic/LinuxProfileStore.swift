import ArpinoCore
import ArpinoWindowsLogic
import Foundation

/// Pins the configuration directory and checks the previous bytes again
/// under the directory lock before publishing any edit.
public final class LinuxProfileStore {
    public let paths: WindowsConfigurationPaths
    private let root: String
    private let folder = LinuxConfigurationFolder()
    private let packaged: Data?

    public init(root: String?, legacyDefault: Data? = nil) throws {
        guard let root, let paths = LinuxConfigurationLocation.paths(root: root) else {
            throw LinuxSettingsError.unreadable
        }
        self.root = root
        self.paths = paths
        self.packaged = legacyDefault
    }

    public func read() throws -> Data? {
        let path = paths.configurationFile
        guard !folder.isLink(paths.directory), !folder.isLink(path) else { throw LinuxSettingsError.unreadable }
        guard folder.exists(path) else { return nil }
        return try folder.read(path, limit: max(SettingsDocument.maximumBytes, WindowsConfigurationLoader.maximumBytes))
    }

    public func decode(_ bytes: Data?) throws -> LinuxProfile {
        // 0.2.x allowed changing guidance in the tray without ever
        // creating a layout. An existing public document takes precedence.
        guard let bytes else { return try withSavedGuidance(LinuxProfile.initial) }
        return try LinuxProfile(bytes, legacyDefault: packaged, guidance: LinuxGuidanceSettings.saved(root: root))
    }

    private func withSavedGuidance(_ document: SettingsDocument) throws -> LinuxProfile {
        guard let choice = LinuxGuidanceSettings.saved(root: root) else { return .init(document: document) }
        let saved = try document.changed(by: .values([
            "controls.guided": .boolean(choice.enabled), "controls.moveToOnlyControl": .boolean(choice.automaticMove)
        ]))
        return .init(document: saved, isLegacy: true)
    }

    public func load() throws -> LinuxProfile { try decode(read()) }

    public func create() throws {
        guard try read() == nil else { throw LinuxSettingsError.exportExists }
        let example = try SettingsDocument(Data(LinuxProfile.example.utf8), defaults: LinuxProfile.defaults)
        try save(withSavedGuidance(example).document, replacing: nil)
    }

    public func save(_ document: SettingsDocument, replacing original: Data?, backup: Bool = true) throws {
        _ = try SettingsDocument(document.data, defaults: LinuxProfile.defaults)
        let path = paths.configurationFile
        guard try read() == original else { throw LinuxSettingsError.changed }
        try folder.replace(path, with: document.data, revision: .reviewed(original, backup: backup))
        guard try read() == document.data else { throw LinuxSettingsError.verify }
    }

    public func export(_ document: SettingsDocument, to path: String) throws {
        try LinuxConfigurationFolder.export(document.data, to: path, avoiding: paths.directory)
    }
}

extension LinuxProfileStore {
    func fallback() -> LinuxProfile? {
        let path = paths.lastKnownGoodFile
        guard !folder.isLink(paths.directory), !folder.isLink(path),
              let bytes = try? folder.read(path, limit: SettingsDocument.maximumBytes) else { return nil }
        return try? decode(bytes)
    }

    func remember(_ bytes: Data) {
        let path = paths.lastKnownGoodFile
        guard !folder.isLink(paths.directory), !folder.isLink(path),
              (try? folder.read(path, limit: SettingsDocument.maximumBytes)) != bytes else { return }
        try? folder.replace(path, with: bytes)
    }
}
