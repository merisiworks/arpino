import ArpinoWindowsLogic

/// Linux input event codes in Core's key vocabulary.
///
/// Codes 1 to 88 are the set 1 scan codes the Windows table already names, so
/// both apps read a key by where it sits on the keyboard and a grid key means
/// the same place everywhere. The keys Windows marks "extended" have their own
/// numbers on Linux and are listed here.
public enum LinuxKeyTable {
    public static let escape: UInt16 = 1
    public static let leftControl: UInt16 = 29
    public static let leftShift: UInt16 = 42
    public static let rightControl: UInt16 = 97
    /// KEY_UNKNOWN: no layout gives it a meaning. Sent alone it only shows the
    /// compositor that a held modifier was used.
    public static let harmless: UInt16 = 240

    private static let extended: [UInt16: UInt32] = [
        96: 0x1C,   // keypad Enter
        97: 0x1D,   // Right Ctrl
        100: 0x38,  // Right Alt
        102: 0x47,  // Home
        103: 0x48,  // Up
        104: 0x49,  // Page Up
        105: 0x4B,  // Left
        106: 0x4D,  // Right
        107: 0x4F,  // End
        108: 0x50,  // Down
        109: 0x51,  // Page Down
        110: 0x52,  // Insert
        111: 0x53,  // Delete
        125: 0x5B,  // Left Meta
        126: 0x5C,  // Right Meta
    ]

    private static func scanCode(_ code: UInt16) -> (UInt32, Bool)? {
        if (1...88).contains(code) { return (UInt32(code), false) }
        return extended[code].map { ($0, true) }
    }

    /// The Core name, or nil for a key Arpino does not use.
    public static func name(_ code: UInt16) -> String? {
        // evdev KEY_F13 ... KEY_F20 are outside the original PC scan-code table.
        if (183...190).contains(code) { return "F\(code - 170)" }
        return scanCode(code).flatMap { WindowsPhysicalKey.name(scanCode: $0.0, isExtended: $0.1) }
    }

    public static func modifier(_ code: UInt16) -> WindowsModifierKey? {
        scanCode(code).flatMap { WindowsPhysicalKey.modifier(scanCode: $0.0, isExtended: $0.1) }
    }

    /// Mouse, pen, touch and game buttons share the key number space. They are
    /// never keyboard keys: Arpino does not resend them.
    public static func isButton(_ code: UInt16) -> Bool {
        (0x100...0x15F).contains(code) || (0x220...0x223).contains(code)
            || (0x2C0...0x2E7).contains(code)
    }

    /// A pen is near a tablet, or fingers are on a touchpad (BTN_TOOL_...):
    /// nothing is pressed by that. The touch itself and the buttons of a pen,
    /// 0x149 to 0x14C, have codes of their own.
    public static func isProximity(_ code: UInt16) -> Bool { (0x140...0x148).contains(code) || (0x14D...0x14F).contains(code) }

    /// Every key Arpino's own keyboard can resend.
    public static let resendable: [UInt16] = (1..<0x2FF).filter { !isButton($0) }

    public static let leftMouseButton: UInt16 = 0x110

    /// The gesture recognizer's button number for a mouse button (left 0,
    /// right 1, middle 2, back 3, forward 4, others after them), or nil.
    public static func mouseButtonIndex(_ code: UInt16) -> UInt8? {
        switch code {
        case 0x110...0x112: UInt8(code - 0x110)
        case 0x113: 3            // BTN_SIDE
        case 0x114: 4            // BTN_EXTRA
        case 0x115: 4            // BTN_FORWARD
        case 0x116: 3            // BTN_BACK
        case 0x117: 5            // BTN_TASK
        default: nil
        }
    }
}
