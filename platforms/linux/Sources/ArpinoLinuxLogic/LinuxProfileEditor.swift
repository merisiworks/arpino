import ArpinoCore
import Foundation
import MerisiCore

/// The settings process has no input devices. Edits use the same bounded
/// reader as the listener. Neither opening Settings nor a rejected draft
/// rewrites the file, including files from an earlier Linux version.
public final class LinuxProfileEditor {
    private let store: LinuxProfileStore
    private let packaged: Data
    private var original: Data?
    public private(set) var document: SettingsDocument
    public private(set) var recoveryOnly = false
    package var configurationPath: String { store.paths.configurationFile }
    public var hasSavedConfiguration: Bool { original != nil && !recoveryOnly }
    private var undoSteps: [SettingsDocument] = []
    private var redoSteps: [SettingsDocument] = []
    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }
    // Autosave can run on every slider step. Keep the bytes from opening
    // Settings once and always preserve the exact revision before an import.
    private var firstSave = true
    private var hasDraft = false
    private var pending: Transfer?

    public init(root: String?, packaged: Data) throws {
        self.packaged = packaged
        store = try LinuxProfileStore(root: root, legacyDefault: packaged)
        original = try store.read()
        do {
            document = try store.decode(original).document
        } catch {
            guard let original else { throw LinuxSettingsError.unreadable }
            if let fields = PlatformSettings.object(original) {
                if let version = fields["schemaVersion"], version != 1 { throw LinuxSettingsError.sourceIncompatible }
                if case .string(let platform) = fields["platformProfile"], !["linux", "windows"].contains(platform) {
                    throw LinuxSettingsError.sourceIncompatible
                }
            }
            recoveryOnly = true
            document = LinuxProfile.initial
        }
    }

    /// An editor operation is one undo step, including a swap of two keys or
    /// all the colors of a palette. Invalid drafts never reach the writer.
    public func edit(_ patch: Data) throws {
        pending = nil
        guard !recoveryOnly else { throw LinuxSettingsError.invalid }
        hasDraft = true
        guard let fields = PlatformSettings.object(patch) else { throw LinuxSettingsError.unsupported }
        let next = try document.changed(by: change(fields))
        if next != document {
            let previous = document
            try write(next)
            undoSteps.append(previous)
            if undoSteps.count > 64 { undoSteps.removeFirst() }
            redoSteps.removeAll()
        }
        hasDraft = false
    }

    public func undo(redo: Bool = false) throws {
        pending = nil
        guard !hasDraft, !recoveryOnly, let target = redo ? redoSteps.last : undoSteps.last
        else { throw LinuxSettingsError.noReview }
        let previous = document
        try write(document.changed(by: .step(from: previous, to: target)))
        if redo {
            redoSteps.removeLast()
            undoSteps.append(previous)
        } else {
            undoSteps.removeLast()
            redoSteps.append(previous)
        }
    }

    private func write(_ next: SettingsDocument, transferring: Bool = false) throws {
        // Also catch changes to the old guidance sidecar during migration.
        if !recoveryOnly, try store.decode(original).document != document { throw LinuxSettingsError.changed }
        try store.save(next, replacing: original, backup: firstSave || transferring)
        firstSave = false
        document = next
        original = next.data
        recoveryOnly = false
    }

    private func change(_ fields: ArpinoCore.JSONObject) throws -> SettingsChange {
        var edits: [SettingsPlace: ArpinoCore.JSONValue] = [:]
        let appearance = document.settings.appearance
        var lookColors = [OverlayLook.standard: appearance.standard.colors, .highContrast: appearance.highContrast.colors]
        var updated: Set<OverlayLook> = []
        let palette: Colorway
        if case .string(let name) = fields["appearance.colorway"], let selected = Colorway(rawValue: name) {
            palette = selected
            for look in OverlayLook.allCases { lookColors[look] = [:]; updated.insert(look) }
        } else { palette = appearance.colorway }

        for (path, field) in fields {
            let place = SettingsPlace(stringLiteral: path)
            if path == "grid.keys", case .array(let rows) = field {
                edits[place] = .array(try rows.map { row in
                    guard case .array(let cells) = row, cells.count == 4 else { throw LinuxSettingsError.grid }
                    let keys = try cells.map { cell -> String in
                        guard case .string(let name) = cell, !name.contains(" ") else { throw LinuxSettingsError.grid }
                        return name
                    }
                    return .string(keys.joined(separator: " "))
                })
            } else if let look = OverlayLook.allCases.first(where: { path.hasPrefix(Self.prefix($0) + ".") }) {
                let partName = String(path.dropFirst(Self.prefix(look).count + 1))
                guard let part = OverlayColor(rawValue: partName), case .string(let color) = field
                else { throw LinuxSettingsError.appearance }
                lookColors[look]?[part] = color == palette.color(of: part, in: look) ? nil : color
                updated.insert(look)
            } else {
                guard PlatformSettings.places.contains(place), path == place.description,
                      place != "appearance.colors", place != "appearance.highContrast.colors"
                else { throw LinuxSettingsError.unsupported }
                edits[place] = field
            }
        }
        for look in updated {
            edits[SettingsPlace(stringLiteral: Self.prefix(look))] = PlatformSettings.colors(lookColors[look] ?? [:])
        }
        return .values(edits)
    }

    public static func prefix(_ look: OverlayLook) -> String {
        look == .standard ? "appearance.colors" : "appearance.highContrast.colors"
    }
}

// MARK: - Configuration files

extension LinuxProfileEditor {
    public struct Review {
        public let id: UUID
        public let source: String
        public let changes: [[String: String]]
        public let repair: Bool
        public let creates: Bool
    }
    private struct Transfer {
        let id: UUID
        let live: LinuxTransferFile?
        let selected: LinuxTransferFile
        let document: SettingsDocument
    }

    private func savedFile() throws -> LinuxTransferFile? {
        guard !hasDraft else { throw LinuxSettingsError.draftOpen }
        guard try store.read() == original else { throw LinuxSettingsError.changed }
        guard let original else { return nil }
        let file = try LinuxTransferFile(store.paths.configurationFile)
        guard file.bytes == original else { throw LinuxSettingsError.changed }
        return file
    }

    public func exportSavedConfiguration(to path: String) throws {
        pending = nil
        guard !recoveryOnly else { throw LinuxSettingsError.noSavedFile }
        // A new user can export the initial document without creating a
        // layout in their settings folder. Check for concurrent edits too.
        _ = try savedFile()
        guard try store.decode(original).document == document else { throw LinuxSettingsError.changed }
        try store.export(document, to: path)
    }

    public func reviewConfiguration(at path: String, operation: LinuxConfigurationOperation) throws -> Review {
        pending = nil
        guard !recoveryOnly || operation == .restore else { throw LinuxSettingsError.invalid }
        let live = try savedFile()
        let selected = try LinuxTransferFile(path)
        guard live?.device != selected.device || live?.inode != selected.inode else { throw LinuxSettingsError.transferFile }
        let header = PlatformSettings.object(selected.bytes)
        let source: String
        let next: SettingsDocument
        if case .string(let name) = header?["platformProfile"] {
            source = name
            var bytes = selected.bytes
            if name == PlatformProfile.macOS.rawValue {
                guard operation == .importSettings else { throw LinuxSettingsError.transferMac }
                guard let candidate = ConfigurationCompiler.compileCompleteMacOSDocument(
                    ConfigurationDocument(data: bytes)).normalizedConfiguration,
                      let local = ConfigurationCompiler.compileCompleteDocument(
                        ConfigurationDocument(data: packaged), requestedPlatform: .linux).normalizedConfiguration
                else { throw LinuxSettingsError.transferInvalid }
                bytes = try LinuxSettingsEditor.translate(candidate, from: .macOS, current: local,
                                                          profile: .linux).canonicalJSON()
            }
            let converted = try LinuxProfile(bytes, legacyDefault: packaged)
            // Older files had no guidance choice. Importing one must not
            // silently turn on pointer movement for a person who disabled it.
            var keep: [SettingsPlace: ArpinoCore.JSONValue] = [:]
            for place: SettingsPlace in ["controls.guided", "controls.moveToOnlyControl", "controls.askChromiumApps",
                                         "shortcuts.pause", "loupe.enabled", "loupe.magnification"] {
                keep[place] = document.settings.values[place]
            }
            next = try converted.document.changed(by: .values(keep))
        } else {
            source = "arpino"
            next = try SettingsDocument(selected.bytes, defaults: LinuxProfile.defaults)
        }
        let before = document.settings
        let compare = !recoveryOnly && (live != nil || operation == .importSettings)
        let places = compare ? next.settings.places(differingFrom: before)
                             : PlatformSettings.places.sorted { $0.description < $1.description }
        var changes = places.map { place in
            ["path": place.description, "old": compare ? before.values[place]?.line ?? "—" : "—",
             "new": next.settings.values[place]?.line ?? "—"]
        }
        if changes.isEmpty && next.data != original && operation == .restore {
            changes.append(["path": "File text", "old": "Current formatting and comments",
                            "new": "Selected formatting and comments, same settings"])
        }
        guard !changes.isEmpty else { throw LinuxSettingsError.noChange }
        let id = UUID()
        pending = Transfer(id: id, live: live, selected: selected, document: next)
        return Review(id: id, source: source, changes: changes, repair: recoveryOnly, creates: live == nil)
    }

    public func cancelConfigurationReview() { pending = nil }

    public func applyConfigurationReview(_ id: UUID) throws {
        let review = pending
        pending = nil
        guard let review, review.id == id else { throw LinuxSettingsError.noReview }
        guard try savedFile() == review.live else { throw LinuxSettingsError.changed }
        guard (try? LinuxTransferFile(review.selected.path)) == review.selected else { throw LinuxSettingsError.selectionChanged }
        try write(review.document, transferring: true)
        undoSteps.removeAll()
        redoSteps.removeAll()
    }
}
