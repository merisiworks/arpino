import ArpinoWindowsLogic
import Foundation
import MerisiCore
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

public enum LinuxConfigurationOperation: Sendable {
    case importSettings
    case restore
}

/// Only the editor retains the approved bytes. The dialog gets a description
/// of the differences and a single-use identifier for this particular review.
public struct LinuxConfigurationReview: Sendable {
    public let id: UUID
    public let sourceProfile: PlatformProfile
    public let changes: [ConfigurationReviewChange]
    public let replacesDamagedFile: Bool
    public let createsFile: Bool
}

struct LinuxReviewedTransfer {
    let id: UUID
    let live: LinuxTransferFile?
    let selected: LinuxTransferFile
    let replacement: Data
    let profile: PlatformProfile
}

/// Bind the review to both bytes and file identity. Read from a nonblocking
/// regular file with a hard byte limit before inspecting the JSON.
struct LinuxTransferFile: Equatable {
    let path: String
    let bytes: Data
    let device: dev_t
    let inode: ino_t

    init(_ path: String) throws {
        let limit = WindowsConfigurationLoader.maximumBytes
        var opened = stat(), named = stat()
        guard path.hasPrefix("/"), !path.utf8.contains(0), path.lowercased().hasSuffix(".json"),
              let data = try? LinuxConfigurationFolder.readRegularFile(path, in: AT_FDCWD, limit: limit,
                  accepting: { file in
                      opened = file
                      return file.st_uid == geteuid() && file.st_nlink == 1
                  }),
              lstat(path, &named) == 0, named.st_dev == opened.st_dev, named.st_ino == opened.st_ino,
              named.st_nlink == 1, named.st_size == data.count, opened.st_size == data.count
        else { throw LinuxSettingsError.transferFile }
        self.path = path
        bytes = data
        device = opened.st_dev
        inode = opened.st_ino
    }
}

extension LinuxSettingsEditor {
    private func savedFile() throws -> LinuxTransferFile? {
        guard !hasDraft else { throw LinuxSettingsError.draftOpen }
        if let original {
            guard let file = try? LinuxTransferFile(path), file.bytes == original else { throw LinuxSettingsError.changed }
            return file
        }
        var entry = stat()
        guard lstat(path, &entry) != 0, errno == ENOENT else { throw LinuxSettingsError.changed }
        return nil
    }

    private static func complete(_ data: Data, on profile: PlatformProfile) throws -> NormalizedConfiguration {
        let result = ConfigurationCompiler.compileCompleteDocument(ConfigurationDocument(data: data),
                                                                     requestedPlatform: profile)
        guard let valid = result.normalizedConfiguration,
              valid.canonicalJSON().count <= WindowsConfigurationLoader.maximumBytes
        else { throw LinuxSettingsError.transferInvalid }
        return valid
    }

    public func exportSavedConfiguration(to destination: String) throws {
        pendingTransfer = nil
        guard let file = try savedFile(), !recoveryOnly else { throw LinuxSettingsError.noSavedFile }
        let normalized = try Self.complete(file.bytes, on: profile)
        _ = try Self.validate(normalized)
        try LinuxConfigurationFolder.export(normalized.canonicalJSON(), to: destination,
                                            avoiding: (path as NSString).deletingLastPathComponent)
    }

    public func reviewConfiguration(at path: String, operation: LinuxConfigurationOperation) throws -> LinuxConfigurationReview {
        pendingTransfer = nil
        let live = try savedFile()
        let selected = try LinuxTransferFile(path)
        guard live?.device != selected.device || live?.inode != selected.inode else { throw LinuxSettingsError.transferFile }
        let document = ConfigurationDocument(data: selected.bytes)
        guard let header = ConfigurationCompiler.inspectStoredDocument(document),
              let name = header.platformProfile, let source = PlatformProfile(rawValue: name)
        else { throw LinuxSettingsError.transferInvalid }
        guard !header.hasUnsupportedVersion else { throw LinuxSettingsError.transferVersion }
        let candidate = try Self.complete(selected.bytes, on: source)
        let current = recoveryOnly ? nil : try Self.complete(self.document, on: profile)
        let next: NormalizedConfiguration
        let destination: PlatformProfile
        switch operation {
        case .importSettings:
            guard let current else { throw LinuxSettingsError.invalid }
            next = try Self.translate(candidate, from: source, current: current, profile: profile)
            guard next.isLinuxSettingsScope(comparedTo: current) else { throw LinuxSettingsError.transferScope }
            destination = profile
        case .restore:
            guard source != .macOS else { throw LinuxSettingsError.transferMac }
            next = candidate
            destination = source
        }
        _ = try Self.validate(next)
        let before: ConfigurationReviewJSONValue
        if let current, live != nil || operation == .importSettings {
            guard let value = ConfigurationReviewJSONValue(compilerCanonicalJSON: current.canonicalJSON()) else {
                throw LinuxSettingsError.invalid
            }
            before = value
        } else {
            // Do not display or interpret text from a broken live file.
            before = .object([:])
        }
        guard let after = ConfigurationReviewJSONValue(compilerCanonicalJSON: next.canonicalJSON())
        else { throw LinuxSettingsError.transferInvalid }
        let changes = ConfigurationReviewDiff.changes(from: before, to: after)
        guard !changes.isEmpty else { throw LinuxSettingsError.noChange }
        let id = UUID()
        pendingTransfer = LinuxReviewedTransfer(id: id, live: live, selected: selected,
                                                replacement: next.canonicalJSON(), profile: destination)
        return LinuxConfigurationReview(id: id, sourceProfile: source, changes: changes,
                                        replacesDamagedFile: recoveryOnly, createsFile: live == nil)
    }

    public func cancelConfigurationReview() { pendingTransfer = nil }

    public func applyConfigurationReview(_ id: UUID) throws {
        let pending = pendingTransfer
        pendingTransfer = nil
        guard let pending, pending.id == id else { throw LinuxSettingsError.noReview }
        guard try savedFile() == pending.live else { throw LinuxSettingsError.changed }
        guard (try? LinuxTransferFile(pending.selected.path)) == pending.selected
        else { throw LinuxSettingsError.selectionChanged }
        // The guarded writer repeats the live revision check under its lock
        // and backs up the prior bytes, including an invalid original.
        try save(pending.replacement, profile: pending.profile)
    }

    static func translate(_ candidate: NormalizedConfiguration, from source: PlatformProfile,
                           current: NormalizedConfiguration, profile: PlatformProfile) throws -> NormalizedConfiguration {
        guard case .object(var incoming) = ConfigurationReviewJSONValue(compilerCanonicalJSON: candidate.canonicalJSON()),
              case .object(let local) = ConfigurationReviewJSONValue(compilerCanonicalJSON: current.canonicalJSON())
        else { throw LinuxSettingsError.transferInvalid }
        incoming["platformProfile"] = .string(profile.rawValue)
        if source == .macOS {
            guard candidate.activationShortcuts() != nil else { throw LinuxSettingsError.opening }
            // Only standalone taps change positions. A Command chord keeps
            // the same physical Meta key, labelled Super on Linux.
            for key in ["activation", "quickActivation"] {
                guard case .object(var binding) = incoming[key], case .string(let modifier) = binding["modifier"]
                else { continue }
                switch modifier {
                case "rightCommand": binding["modifier"] = "rightControl"
                case "rightOption": binding["modifier"] = "rightAlt"
                default: throw LinuxSettingsError.opening
                }
                incoming[key] = .object(binding)
            }
            // Linux uses the second Display tap for Window Grid. The pause
            // assignment is made by KDE, not an imported configuration.
            for key in ["windowActivation", "dialogActivation", "pauseToggle"] { incoming[key] = local[key] }
        }
        let data = Data(ConfigurationReviewJSONValue.object(incoming).canonicalString.utf8)
        return try Self.complete(data, on: profile)
    }
}
