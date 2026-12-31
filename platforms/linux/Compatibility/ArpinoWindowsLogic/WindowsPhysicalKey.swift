import MerisiCore

/// Names a key by where it sits on the keyboard, in the same vocabulary the
/// Core and the Mac adapter use ("A", "Semicolon", "ArrowUp", ...).
///
/// Windows reports two numbers for a key. The virtual-key code follows the
/// active layout: on a French keyboard the key right of Caps Lock reports Q.
/// The scan code follows the position. Arpino's grid is positional, exactly as
/// the Mac adapter's `kVK_ANSI_*` codes are, so this map reads scan codes
/// (set 1, as delivered in `KBDLLHOOKSTRUCT.scanCode`) plus the extended flag.
public enum WindowsPhysicalKey {
    /// The Core key name for a scan code, or nil for a key Arpino does not
    /// use. Unmapped keys always pass through untouched.
    public static func name(scanCode: UInt32, isExtended: Bool) -> String? {
        isExtended ? extendedKeys[scanCode] : plainKeys[scanCode]
    }

    /// A modifier and its side, or nil when the scan code is not a modifier.
    public static func modifier(scanCode: UInt32, isExtended: Bool) -> WindowsModifierKey? {
        switch (scanCode, isExtended) {
        case (0x2A, false): .leftShift
        case (0x36, false): .rightShift
        case (0x1D, false): .leftControl
        case (0x1D, true): .rightControl
        case (0x38, false): .leftAlt
        case (0x38, true): .rightAlt
        case (0x5B, true): .leftWindows
        case (0x5C, true): .rightWindows
        default: nil
        }
    }

    private static let plainKeys: [UInt32: String] = [
        0x01: "Escape",
        0x02: "1", 0x03: "2", 0x04: "3", 0x05: "4", 0x06: "5",
        0x07: "6", 0x08: "7", 0x09: "8", 0x0A: "9", 0x0B: "0",
        0x0C: "Minus", 0x0D: "Equal",
        // The Mac adapter calls the backward-delete key "Delete"; same key.
        0x0E: "Delete",
        0x0F: "Tab",
        0x10: "Q", 0x11: "W", 0x12: "E", 0x13: "R", 0x14: "T",
        0x15: "Y", 0x16: "U", 0x17: "I", 0x18: "O", 0x19: "P",
        0x1A: "LeftBracket", 0x1B: "RightBracket",
        // The keypad's Enter is the extended form of this code. It stays
        // unmapped, as on the Mac, so one key's release can never pair with
        // the other's press.
        0x1C: "Return",
        0x1E: "A", 0x1F: "S", 0x20: "D", 0x21: "F", 0x22: "G",
        0x23: "H", 0x24: "J", 0x25: "K", 0x26: "L",
        0x27: "Semicolon", 0x28: "Quote", 0x29: "Grave",
        0x2B: "Backslash",
        0x2C: "Z", 0x2D: "X", 0x2E: "C", 0x2F: "V", 0x30: "B",
        0x31: "N", 0x32: "M",
        0x33: "Comma", 0x34: "Period", 0x35: "Slash",
        0x39: "Space",
        0x3B: "F1", 0x3C: "F2", 0x3D: "F3", 0x3E: "F4", 0x3F: "F5",
        0x40: "F6", 0x41: "F7", 0x42: "F8", 0x43: "F9", 0x44: "F10",
        0x57: "F11", 0x58: "F12",
    ]

    // Without the extended flag these codes are the number pad, which stays
    // unmapped.
    private static let extendedKeys: [UInt32: String] = [
        0x48: "ArrowUp", 0x50: "ArrowDown", 0x4B: "ArrowLeft", 0x4D: "ArrowRight",
        0x49: "PageUp", 0x51: "PageDown",
    ]
}

public enum WindowsModifierKey: String, CaseIterable, Hashable, Sendable {
    case leftShift, rightShift
    case leftControl, rightControl
    case leftAlt, rightAlt
    case leftWindows, rightWindows

    /// The Core's side-less modifier. The Windows key is `meta`, as Command is
    /// on the Mac.
    public var portable: PortableModifier {
        switch self {
        case .leftShift, .rightShift: .shift
        case .leftControl, .rightControl: .control
        case .leftAlt, .rightAlt: .alt
        case .leftWindows, .rightWindows: .meta
        }
    }
}
