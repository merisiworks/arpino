import Carbon.HIToolbox
import CoreGraphics
import ArpinoCore

/// Turns the events of macOS into the values of the core. A key has the name of its position on a US keyboard, not of
/// the character that it types. A key that has no job anywhere, such as Home, has only its number.
enum MacInputEventAdapter {
    static func normalized(
        from event: CGEvent, isBesideMouseButton: Bool = false, isDown: (OrdinaryInput) -> Bool = isDown
    ) -> KeyEvent? {
        guard
            let keyCode = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)),
            let phase = phase(for: event.type)
        else {
            return nil
        }

        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        return KeyEvent(
            physicalKey: physicalKey(for: keyCode) ?? "Key \(keyCode)",
            phase: phase,
            modifiers: modifiers(from: event.flags),
            isRepeat: isRepeat,
            canBeRead: phase == .up || isRepeat || isDown(.key(keyCode)),
            isBesideMouseButton: isBesideMouseButton
        )
    }

    /// Whether a key with this name is held now.
    static func keyIsDown(_ name: String) -> Bool {
        keyCodes[name].map { isDown(.key($0)) } ?? false
    }

    /// The table of `physicalKey(for:)`, the other way round.
    static let keyCodes: [String: CGKeyCode] = Dictionary(uniqueKeysWithValues:
        (CGKeyCode(0)...255).compactMap { code in physicalKey(for: code).map { ($0, code) } })

    static func physicalKey(for keyCode: UInt16) -> String? {
        switch keyCode {
        case UInt16(kVK_ANSI_A): "A"
        case UInt16(kVK_ANSI_S): "S"
        case UInt16(kVK_ANSI_D): "D"
        case UInt16(kVK_ANSI_F): "F"
        case UInt16(kVK_ANSI_G): "G"
        case UInt16(kVK_ANSI_H): "H"
        case UInt16(kVK_ANSI_J): "J"
        case UInt16(kVK_ANSI_K): "K"
        case UInt16(kVK_ANSI_L): "L"
        case UInt16(kVK_ANSI_Semicolon): "Semicolon"
        case UInt16(kVK_ANSI_Q): "Q"
        case UInt16(kVK_ANSI_W): "W"
        case UInt16(kVK_ANSI_E): "E"
        case UInt16(kVK_ANSI_R): "R"
        case UInt16(kVK_ANSI_T): "T"
        case UInt16(kVK_ANSI_Y): "Y"
        case UInt16(kVK_ANSI_U): "U"
        case UInt16(kVK_ANSI_O): "O"
        case UInt16(kVK_ANSI_N): "N"
        case UInt16(kVK_ANSI_Minus): "Minus"
        case UInt16(kVK_ANSI_Equal): "Equal"
        case UInt16(kVK_ANSI_Grave): "Grave"
        case UInt16(kVK_ANSI_Quote): "Quote"
        case UInt16(kVK_ANSI_0): "0"
        case UInt16(kVK_ANSI_1): "1"
        case UInt16(kVK_ANSI_2): "2"
        case UInt16(kVK_ANSI_3): "3"
        case UInt16(kVK_ANSI_4): "4"
        case UInt16(kVK_ANSI_5): "5"
        case UInt16(kVK_ANSI_6): "6"
        case UInt16(kVK_ANSI_7): "7"
        case UInt16(kVK_ANSI_8): "8"
        case UInt16(kVK_ANSI_9): "9"
        case UInt16(kVK_F1): "F1"
        case UInt16(kVK_F2): "F2"
        case UInt16(kVK_F3): "F3"
        case UInt16(kVK_F4): "F4"
        case UInt16(kVK_F5): "F5"
        case UInt16(kVK_F6): "F6"
        case UInt16(kVK_F7): "F7"
        case UInt16(kVK_F8): "F8"
        case UInt16(kVK_F9): "F9"
        case UInt16(kVK_F10): "F10"
        case UInt16(kVK_F11): "F11"
        case UInt16(kVK_F12): "F12"
        case UInt16(kVK_F13): "F13"
        case UInt16(kVK_F14): "F14"
        case UInt16(kVK_F15): "F15"
        case UInt16(kVK_F16): "F16"
        case UInt16(kVK_F17): "F17"
        case UInt16(kVK_F18): "F18"
        case UInt16(kVK_F19): "F19"
        case UInt16(kVK_F20): "F20"
        case UInt16(kVK_Space): "Space"
        case UInt16(kVK_ANSI_LeftBracket): "LeftBracket"
        case UInt16(kVK_ANSI_RightBracket): "RightBracket"
        case UInt16(kVK_Delete): "Delete"
        case UInt16(kVK_Tab): "Tab"
        case UInt16(kVK_ANSI_P): "P"
        case UInt16(kVK_ANSI_Z): "Z"
        case UInt16(kVK_ANSI_X): "X"
        case UInt16(kVK_ANSI_C): "C"
        case UInt16(kVK_ANSI_V): "V"
        case UInt16(kVK_ANSI_B): "B"
        case UInt16(kVK_ANSI_Backslash): "Backslash"
        case UInt16(kVK_ANSI_I): "I"
        case UInt16(kVK_ANSI_M): "M"
        case UInt16(kVK_ANSI_Comma): "Comma"
        case UInt16(kVK_ANSI_Period): "Period"
        case UInt16(kVK_ANSI_Slash): "Slash"
        case UInt16(kVK_UpArrow): "ArrowUp"
        case UInt16(kVK_DownArrow): "ArrowDown"
        case UInt16(kVK_LeftArrow): "ArrowLeft"
        case UInt16(kVK_RightArrow): "ArrowRight"
        case UInt16(kVK_Escape): "Escape"
        case UInt16(kVK_Return): "Return"
        case UInt16(kVK_PageUp): "PageUp"
        case UInt16(kVK_PageDown): "PageDown"
        // The extra keys of European and Japanese keyboards, and the keypad.
        case UInt16(kVK_ISO_Section): "Section"
        case UInt16(kVK_JIS_Yen): "Yen"
        case UInt16(kVK_JIS_Underscore): "Underscore"
        case UInt16(kVK_JIS_KeypadComma): "KeypadComma"
        case UInt16(kVK_ANSI_KeypadDecimal): "KeypadDecimal"
        case UInt16(kVK_ANSI_KeypadPlus): "KeypadPlus"
        case UInt16(kVK_ANSI_KeypadMinus): "KeypadMinus"
        case UInt16(kVK_ANSI_KeypadMultiply): "KeypadMultiply"
        case UInt16(kVK_ANSI_KeypadDivide): "KeypadDivide"
        case UInt16(kVK_ANSI_KeypadEquals): "KeypadEquals"
        // Not "Return": the release of one key could then end the press of the other.
        case UInt16(kVK_ANSI_KeypadEnter): "KeypadEnter"
        case UInt16(kVK_ANSI_Keypad0): "Keypad0"
        case UInt16(kVK_ANSI_Keypad1): "Keypad1"
        case UInt16(kVK_ANSI_Keypad2): "Keypad2"
        case UInt16(kVK_ANSI_Keypad3): "Keypad3"
        case UInt16(kVK_ANSI_Keypad4): "Keypad4"
        case UInt16(kVK_ANSI_Keypad5): "Keypad5"
        case UInt16(kVK_ANSI_Keypad6): "Keypad6"
        case UInt16(kVK_ANSI_Keypad7): "Keypad7"
        case UInt16(kVK_ANSI_Keypad8): "Keypad8"
        case UInt16(kVK_ANSI_Keypad9): "Keypad9"
        // The keys of macOS in the top row. Carbon has no names for them.
        case 131: "Launchpad"
        case 160: "MissionControl"
        case 176: "Dictation"
        case 177: "Spotlight"
        case 178: "Focus"
        default: nil
        }
    }

    private static func phase(for type: CGEventType) -> KeyPhase? {
        switch type {
        case .keyDown: .down
        case .keyUp: .up
        default: nil
        }
    }

    /// A modifier of macOS, and the bits that tell its left key from its right one (IOLLEvent.h). An event can lack
    /// them.
    struct ModifierSides {
        let flag: CGEventFlags
        let left: UInt64
        let right: UInt64
        let rightKeyCode: Int
        /// The tap on the right key.
        let tap: ActivationGestureModifier
    }

    static let modifierSides = [
        ModifierSides(flag: .maskCommand, left: 0x08, right: 0x10, rightKeyCode: kVK_RightCommand, tap: .rightCommand),
        ModifierSides(flag: .maskAlternate, left: 0x20, right: 0x40, rightKeyCode: kVK_RightOption, tap: .rightOption),
        ModifierSides(
            flag: .maskControl, left: 0x01, right: 0x2000, rightKeyCode: kVK_RightControl, tap: .rightControl),
        ModifierSides(flag: .maskShift, left: 0x02, right: 0x04, rightKeyCode: kVK_RightShift, tap: .rightShift),
    ]

    /// What an event means for a tap on a modifier key.
    static func tapEvent(from event: CGEvent) -> ModifierTapEvent {
        let type = event.type, code = event.getIntegerValueField(.keyboardEventKeycode)
        switch type {
        case .keyDown, .keyUp:
            return UInt16(exactly: code).map { .ordinary(.key($0), isDown: type == .keyDown) } ?? .other
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return .ordinary(button(of: event), isDown: true)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return .ordinary(button(of: event), isDown: false)
        case .flagsChanged: break
        default: return .other
        }
        // The flag of a modifier must agree with the bits of its two keys. Otherwise nobody knows which key is down.
        let flags = event.flags, held = flags.rawValue
        guard modifierSides.allSatisfy({ (held & ($0.left | $0.right) != 0) == flags.contains($0.flag) }),
              let key = modifierSides.first(where: { $0.rightKeyCode == Int(code) }) else { return .other }
        // Caps Lock that is on does not count as a held key.
        let othersAreHeld = flags.contains(.maskSecondaryFn) || held & key.left != 0
            || modifierSides.contains { $0.tap != key.tap && flags.contains($0.flag) }
        return .modifier(key.tap, isDown: held & key.right != 0, alone: !othersAreHeld)
    }

    private static func button(of event: CGEvent) -> OrdinaryInput {
        .button(UInt32(truncatingIfNeeded: event.getIntegerValueField(.mouseEventButtonNumber)))
    }

    /// Whether this key or button is held now, as the keyboard and the mouse say themselves.
    ///
    /// macOS shows a key here before Arpino gets its press, and the read takes less than a microsecond. macOS also
    /// knows what the apps have got (`.combinedSessionState`). That does not help here: a key that Arpino takes never
    /// reaches an app, so it would look up while it is held.
    static func isDown(_ input: OrdinaryInput) -> Bool {
        switch input {
        case .key(let code): CGEventSource.keyState(.hidSystemState, key: code)
        case .button(let number):
            CGMouseButton(rawValue: number).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
        }
    }

    private static func modifiers(from flags: CGEventFlags) -> Set<KeyModifier> {
        var result: Set<KeyModifier> = []
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        return result
    }
}
