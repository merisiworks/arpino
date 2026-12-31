import Foundation
import MerisiCore

/// Keep host preferences separate from the portable grid layout. Replacing
/// config.json must never opt the user into pointer output.
private struct LinuxPreferenceFile: Sendable {
    let directory: String?
    let name: String

    init(_ name: String, root: String?) {
        directory = root.flatMap { LinuxConfigurationLocation.paths(root: $0)?.directory }
        self.name = name
    }

    fileprivate func open() -> (LinuxConfigurationFolder, String)? {
        guard let directory else { return nil }
        let folder = LinuxConfigurationFolder()
        let path = directory + "/" + name
        guard !folder.isLink(directory), !folder.isLink(path) else { return nil }
        return (folder, path)
    }

    func read(limit: Int) -> Data? {
        guard let (folder, path) = open() else { return nil }
        return try? folder.read(path, limit: limit)
    }

    func save(_ data: Data) -> Bool {
        guard let (folder, path) = open() else { return false }
        do {
            try folder.replace(path, with: data)
            return true
        } catch { return false }
    }

    var isOn: Bool {
        guard let data = read(limit: 32) else { return false }
        return (try? JSONDecoder().decode(Bool.self, from: data)) == true
    }

    func save(_ value: Bool) -> Bool { save(Data((value ? "true\n" : "false\n").utf8)) }
}

public struct LinuxPointerActionsStore: Sendable {
    private let file: LinuxPreferenceFile

    public init(root: String?) { file = LinuxPreferenceFile("pointer-actions.json", root: root) }

    public var savedOn: Bool { file.isOn }
    public func save(_ value: Bool) -> Bool { file.save(value) }
}

/// Like the Mac welcome, commit suppression before showing the guide. Only
/// absence is an invitation. A damaged, newer or inaccessible marker stays
/// untouched, and a concurrent launch cannot win the same first offer.
public enum LinuxFirstRunWelcome {
    public static func claim(root: String?) -> Bool {
        let file = LinuxPreferenceFile("getting-started.json", root: root)
        guard let (folder, path) = file.open(), !folder.exists(path) else { return false }
        let marker = Data(#"{"version":1,"automaticOffersSuppressed":true}"#.utf8)
        do {
            try folder.replace(path, with: marker, revision: .reviewed(nil, backup: false))
            return file.read(limit: marker.count) == marker
        } catch { return false }
    }
}

public struct LinuxFreeShortcutStore: Sendable {
    private let file: LinuxPreferenceFile

    public init(root: String?) { file = LinuxPreferenceFile("free-shortcut.json", root: root) }
    public var savedOn: Bool { file.isOn }
    public func save(_ value: Bool) -> Bool { file.save(value) }
}

/// KDE owns the assignment. Keep only the choice to use it across launches.
public struct LinuxPauseShortcutStore: Sendable {
    private let file: LinuxPreferenceFile

    public init(root: String?) { file = LinuxPreferenceFile("pause-shortcut.json", root: root) }
    public var savedOn: Bool { file.isOn }
    public func save(_ value: Bool) -> Bool { file.save(value) }

    /// XDG Shortcuts syntax uses XKB names, not localized display strings.
    public static func preferredTrigger(_ chord: InputChord) -> String? {
        guard ActivationShortcut.isSupported(chord), !chord.modifiers.contains(.function) else { return nil }
        let modifiers: [(PortableModifier, String)] = [
            (.control, "CTRL"), (.alt, "ALT"), (.shift, "SHIFT"), (.meta, "LOGO")
        ]
        let keys = [
            "Space": "space", "Semicolon": "semicolon", "LeftBracket": "bracketleft",
            "RightBracket": "bracketright", "Minus": "minus", "Equal": "equal", "Grave": "grave",
            "Quote": "apostrophe", "Comma": "comma", "Period": "period", "Slash": "slash",
            "ArrowUp": "Up", "ArrowDown": "Down", "ArrowLeft": "Left", "ArrowRight": "Right"
        ]
        let physical = chord.physicalKey
        let key = keys[physical] ?? (physical.count == 1 ? physical.lowercased() : physical)
        return (modifiers.compactMap { chord.modifiers.contains($0.0) ? $0.1 : nil } + [key]).joined(separator: "+")
    }
}

public struct LinuxGuidanceSettings: Sendable, Equatable, Codable {
    public var enabled: Bool
    public var automaticMove: Bool
    public var mode: SelectionGuidanceMode { enabled ? .guided : .exactGrid }

    public init(enabled: Bool = true, automaticMove: Bool = true) {
        self.enabled = enabled
        self.automaticMove = automaticMove
    }

    public static func load(root: String?) -> Self {
        saved(root: root) ?? Self()
    }

    public static func saved(root: String?) -> Self? {
        guard let data = LinuxPreferenceFile("guidance.json", root: root).read(limit: 256) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    public func save(root: String?) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        return LinuxPreferenceFile("guidance.json", root: root).save(data)
    }
}

/// Target guidance is a host preference. It saves immediately, independently
/// of any layout draft, and never creates a config.json backup.
final class LinuxGuidanceEditor {
    private let folder: LinuxConfigurationFolder
    private let path: String
    private var original: Data?
    private(set) var choice = LinuxGuidanceSettings()

    init?(root: String?) {
        guard let (folder, path) = LinuxPreferenceFile("guidance.json", root: root).open() else { return nil }
        self.folder = folder
        self.path = path
        if folder.exists(path) {
            guard let data = try? folder.read(path, limit: 256),
                  let saved = try? JSONDecoder().decode(LinuxGuidanceSettings.self, from: data) else { return nil }
            original = data
            choice = saved
        }
    }

    func save(_ value: LinuxGuidanceSettings) throws {
        let data = try JSONEncoder().encode(value)
        try folder.replace(path, with: data, revision: .reviewed(original, backup: false))
        original = data
        choice = value
    }
}
