import Carbon.HIToolbox
@preconcurrency import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// What an event of macOS means: which key it is, and what it does to a tap on a modifier key.

// MARK: Keys

/// The code of each key that has a name. They are written out here, so that a slip in the app's table shows.
private let codesOfKeys: [String: CGKeyCode] = [
    "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13,
    "E": 14, "R": 15, "Y": 16, "T": 17, "O": 31, "U": 32, "I": 34, "P": 35, "L": 37, "J": 38, "K": 40, "N": 45,
    "M": 46,
    "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
    "Equal": 24, "Minus": 27, "RightBracket": 30, "LeftBracket": 33, "Quote": 39, "Semicolon": 41,
    "Backslash": 42, "Comma": 43, "Slash": 44, "Period": 47, "Grave": 50,
    "Return": 36, "Tab": 48, "Space": 49, "Delete": 51, "Escape": 53,
    "F1": 122, "F2": 120, "F3": 99, "F4": 118, "F5": 96, "F6": 97,
    "F7": 98, "F8": 100, "F9": 101, "F10": 109, "F11": 103, "F12": 111,
    "F13": 105, "F14": 107, "F15": 113, "F16": 106, "F17": 64, "F18": 79, "F19": 80, "F20": 90,
    "PageUp": 116, "PageDown": 121, "ArrowLeft": 123, "ArrowRight": 124, "ArrowDown": 125, "ArrowUp": 126,
    "Section": 10, "Yen": 93, "Underscore": 94, "KeypadComma": 95, "KeypadDecimal": 65, "KeypadMultiply": 67,
    "KeypadPlus": 69, "KeypadDivide": 75, "KeypadEnter": 76, "KeypadMinus": 78, "KeypadEquals": 81,
    "Keypad0": 82, "Keypad1": 83, "Keypad2": 84, "Keypad3": 85, "Keypad4": 86, "Keypad5": 87, "Keypad6": 88,
    "Keypad7": 89, "Keypad8": 91, "Keypad9": 92,
    "Launchpad": 131, "MissionControl": 160, "Dictation": 176, "Spotlight": 177, "Focus": 178,
]

@Test("Each key that types or has a job has the name of its place on a US keyboard, and no two keys share a name")
func namesOfKeys() {
    #expect(MacInputEventAdapter.keyCodes == codesOfKeys)
    // Escape always closes a mode, so no setting can use it.
    #expect(Set(KeyNames.all + KeyNames.extraTypingKeys + ["Escape"]).union(KeyNames.ofMacOS) == Set(codesOfKeys.keys))
    #expect(!MacInputEventAdapter.keyIsDown("NotAKey"))
}

/// A key event as the runtime gets it, from a keyboard that shows each key that is held.
private func normalized(_ event: CGEvent) -> KeyEvent? {
    MacInputEventAdapter.normalized(from: event, isDown: { _ in true })
}

@Test("A key event keeps its modifiers, and whether it is a repeat. Fn and Caps Lock are no modifiers")
func normalizedKeyEvents() {
    #expect(normalized(.key(kVK_Space, flags: [.maskCommand, .maskShift]))
        == KeyEvent(physicalKey: "Space", phase: .down, modifiers: [.command, .shift]))
    #expect(normalized(.key(kVK_Escape, isDown: false)) == KeyEvent(physicalKey: "Escape", phase: .up))

    let repeated = CGEvent.key(
        kVK_ANSI_A, flags: [.maskControl, .maskAlternate, .maskSecondaryFn, .maskAlphaShift])
    repeated.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
    #expect(normalized(repeated) == KeyEvent(
        physicalKey: "A", phase: .down, modifiers: [.control, .option], isRepeat: true))

    #expect(normalized(.key(kVK_ForwardDelete)) == KeyEvent(physicalKey: "Key 117", phase: .down), "it has no job")
    #expect(normalized(.modifier(kVK_ANSI_A, flags: [])) == nil, "not a press or a release")
}

@Test("A press says whether the keyboard shows its key. If not, another program has sent it")
func pressOfAnotherProgram() {
    let shown: [OrdinaryInput] = [.key(UInt16(kVK_ANSI_W))]
    for (code, isShown) in [(kVK_ANSI_W, true), (kVK_ANSI_A, false)] {
        let press = MacInputEventAdapter.normalized(from: .key(code), isDown: shown.contains)
        #expect(press?.canBeRead == isShown)
    }
}

// MARK: Taps on a modifier key

private func tapEvent(_ event: CGEvent) -> ModifierTapEvent { MacInputEventAdapter.tapEvent(from: event) }

@Test("The bit of its side says whether a right modifier key is down", arguments: ActivationGestureModifier.allCases)
func rightModifierKey(key: ActivationGestureModifier) {
    func change(_ flags: CGEventFlags) -> ModifierTapEvent { tapEvent(.modifier(key.keyCode, flags: flags)) }
    #expect(change(key.flags) == .modifier(key, isDown: true, alone: true))
    #expect(change([]) == .modifier(key, isDown: false, alone: true))
    // Caps Lock that is on is not a key that is held.
    #expect(change(key.flags.union(.maskAlphaShift)) == .modifier(key, isDown: true, alone: true))

    let others: [CGEventFlags] = [
        .leftCommand, .rightCommand, .leftOption, .rightOption, .leftControl, .rightControl, .leftShift, .rightShift,
        .maskSecondaryFn,
    ].filter { $0 != key.flags }
    #expect(others.count == 8)
    for held in others {
        #expect(change(key.flags.union(held)) == .modifier(key, isDown: true, alone: false))
        #expect(change(held) == .modifier(key, isDown: false, alone: false))
    }

    // The modifier without a side, and a side without the modifier.
    let modifier = key.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
    #expect(change(modifier) == .other)
    #expect(change(key.flags.subtracting(modifier)) == .other)
}

@Test("Other keys and buttons are told apart, whatever flags their events have")
func otherInputDuringATap() {
    for code in [kVK_ANSI_A, kVK_ANSI_KeypadEnter, kVK_ForwardDelete] {
        for isDown in [true, false] {
            for flags in [[], .leftCommand] as [CGEventFlags] {
                #expect(tapEvent(.key(code, isDown: isDown, flags: flags))
                    == .ordinary(.key(UInt16(code)), isDown: isDown))
            }
        }
    }
    let buttons: [(down: CGEventType, up: CGEventType, number: UInt32)] = [
        (.leftMouseDown, .leftMouseUp, 0), (.rightMouseDown, .rightMouseUp, 1), (.otherMouseDown, .otherMouseUp, 4),
    ]
    for button in buttons {
        for type in [button.down, button.up] {
            let event = CGEvent.button(type)
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button.number))
            #expect(tapEvent(event) == .ordinary(.button(button.number), isDown: type == button.down))
        }
    }
    #expect(tapEvent(.scroll(.wheel)) == .other)
    #expect(tapEvent(.modifier(kVK_CapsLock, flags: .maskAlphaShift)) == .other)
    #expect(tapEvent(.modifier(kVK_Command, flags: .leftCommand)) == .other)
}
