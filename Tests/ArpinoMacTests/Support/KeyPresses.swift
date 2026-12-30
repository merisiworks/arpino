import AppKit
import Carbon.HIToolbox
import Testing

/// The keys that tests press, with their places on an ANSI keyboard.
extension UInt16 {
    static let keyA = UInt16(kVK_ANSI_A)
    static let keyB = UInt16(kVK_ANSI_B)
    static let keyO = UInt16(kVK_ANSI_O)
    static let keyP = UInt16(kVK_ANSI_P)
    static let keyQ = UInt16(kVK_ANSI_Q)
    static let keyS = UInt16(kVK_ANSI_S)
    static let keyW = UInt16(kVK_ANSI_W)
    static let keyZ = UInt16(kVK_ANSI_Z)
    static let key1 = UInt16(kVK_ANSI_1)
    static let keyF8 = UInt16(kVK_F8)
    static let keyF13 = UInt16(kVK_F13)
    static let keyReturn = UInt16(kVK_Return)
    static let keySpace = UInt16(kVK_Space)
    static let keyEscape = UInt16(kVK_Escape)
    static let keyKeypadEnter = UInt16(kVK_ANSI_KeypadEnter)
    /// Arpino has no name for this one.
    static let keyHome = UInt16(kVK_Home)
}

extension NSWindow {
    /// The event of a key press in this window. It goes only to the views and windows that the test gives it to.
    func press(
        _ key: UInt16, _ character: String, _ modifiers: NSEvent.ModifierFlags = [], isARepeat: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: windowNumber,
            context: nil, characters: character, charactersIgnoringModifiers: character.lowercased(),
            isARepeat: isARepeat, keyCode: key), sourceLocation: sourceLocation)
    }
}
