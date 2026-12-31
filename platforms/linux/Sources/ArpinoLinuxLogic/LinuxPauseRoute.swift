import Foundation
import MerisiCore

/// While Arpino holds the keyboards, KDE can receive only keys passed through
/// by the listener. Recognize a single unambiguous KDE chord, never an
/// unmodified key or a sequence. This only routes the original key pair.
/// Only the portal's Activated signal may actually change the pause state.
public final class LinuxPauseRoute: @unchecked Sendable {
    private struct Assignment {
        let key: String
        let modifiers: Set<PortableModifier>
    }
    private let lock = NSLock()
    private var shortcut: Assignment?

    public init() {}

    public func update(assignment: String?) {
        let binding = assignment.flatMap(Self.parse)
        lock.withLock { shortcut = binding }
    }

    private static func parse(_ label: String) -> Assignment? {
        let parts = label.split(separator: "+", omittingEmptySubsequences: false)
        guard parts.count >= 3, let key = parts.last, !key.isEmpty else { return nil }
        let names: [Substring: PortableModifier] = ["Ctrl": .control, "Alt": .alt, "Shift": .shift, "Meta": .meta]
        let modifiers = Set(parts.dropLast().compactMap { names[$0] })
        guard modifiers.count == parts.count - 1 else { return nil }
        return Assignment(key: String(key), modifiers: modifiers)
    }

    public func passes(_ chord: InputChord) -> Bool {
        guard let binding = lock.withLock({ shortcut }), chord.modifiers == binding.modifiers,
              ActivationShortcut.isSupported(chord) else { return false }
        let key: String = switch chord.physicalKey {
        case "ArrowLeft": "Left"
        case "ArrowRight": "Right"
        case "ArrowUp": "Up"
        case "ArrowDown": "Down"
        default: KeyLegends.glyph(forKey: chord.physicalKey)
        }
        return key == binding.key
    }
}
