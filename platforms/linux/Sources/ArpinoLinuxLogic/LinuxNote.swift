/// Something the person should know although Arpino is running, as a line in the
/// tray menu. One plain sentence each.
public enum LinuxNote: CaseIterable, Sendable {
    /// Another program holds a keyboard.
    case keyboardShared
    /// A keyboard or a mouse is there that Arpino cannot read, or a key of it
    /// may be stuck.
    case deviceUnreadable
    case pointerUnknown
    case virtualInputUnavailable
    /// KWin has not opened the keyboard and mouse that Arpino made.
    case outputNotAccepted
    /// A click, a scroll or a key that Arpino had begun may still come out.
    case outputPending
    /// The machine went to sleep and nobody said that it is awake.
    case sleepNotEnded

    public var text: String {
        switch self {
        case .keyboardShared: "The grid cannot open: another program is holding a keyboard."
        case .deviceUnreadable:
            "The grid cannot open: a keyboard or mouse cannot be read. Plugging it in again may help."
        case .virtualInputUnavailable:
            "Arpino could not create its virtual keyboard and mouse. Check access to /dev/uinput."
        case .outputNotAccepted: "The grid cannot open: KDE has not accepted Arpino's own keyboard and mouse."
        case .outputPending:
            "Arpino has not stopped completely yet: the system has not finished its last click or key."
        case .sleepNotEnded:
            "Arpino was not told that the computer is awake again, so it is waiting. Choose Resume Arpino to go on."
        case .pointerUnknown: "The grid cannot open: KDE does not say where the pointer is."
        }
    }
}

/// What the guide can invite someone to try. Use the listener's facts,
/// independent of the tray wording or an unrelated configuration warning.
public enum LinuxGuideAvailability: String, Sendable {
    case ready, access, paused, editing, waiting

    public init(sessionUsable: Bool, editing: Bool, paused: Bool, listening: Bool, notes: Set<LinuxNote>) {
        if !sessionUsable || notes.contains(.outputPending) || notes.contains(.sleepNotEnded) {
            self = .waiting
        } else if editing {
            self = .editing
        } else if paused {
            self = .paused
        } else if notes.contains(.virtualInputUnavailable) || notes.contains(.deviceUnreadable) {
            self = .access
        } else if !notes.isEmpty {
            self = .waiting
        } else {
            self = listening ? .ready : .access
        }
    }
}
