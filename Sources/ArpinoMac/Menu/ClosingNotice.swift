import ArpinoCore

/// Why the last mode closed although the person did not leave it, or why it did not open.
///
/// A note near the pointer shows the words once, and VoiceOver says them with it. The first lines of the menu keep the
/// reason while Arpino is ready. The next mode, a Pause and a fault end both.
public struct ClosingNotice: Equatable, Sendable {
    /// What the note near the pointer does now.
    public enum Step: Equatable, Sendable {
        /// Shows these words, in place of a note that is still there.
        case show(String)
        case hide
        /// Goes on as it is. A note goes away by itself after a while.
        case keep
    }

    /// For the menu.
    public private(set) var reason: ClosingReason?

    public init() {}

    /// Takes the next status of the runtime. It can come late, when the next mode is open already. `phase` says where
    /// the runtime is now, so that no note appears over that mode.
    public mutating func take(_ status: RuntimeStatus, phase: RuntimePhase?) -> Step {
        switch status {
        case .modeClosed(let reason):
            self.reason = reason
            return phase == .ready ? .show(reason.words) : .hide
        case .ready: return .keep
        case .modeOpen, .paused, .unavailable, .stopped, .quitting:
            reason = nil
            return .hide
        }
    }
}

extension ClosingReason {
    /// For the note near the pointer.
    var words: String {
        switch self {
        // Nothing has appeared on the screen, so without these words the key would seem dead.
        case .window(.unavailable): "Nothing opened: Arpino found no front window that it can read"
        case .window(.spanningDisplays): "Nothing opened: the front window is on more than one display"
        case .window(.tooSmall): "Nothing opened: the front window is too small for the grid"
        case .controlChanged: "Nothing was clicked: the control may have moved"
        case .clickCancelledByKey: "Nothing was clicked: another key came before the click"
        case .clickCancelledByScroll: "Nothing was clicked: the page was scrolled before the click"
        case .clickCancelledByAppChange: "Nothing was clicked: another app came to the front first"
        case .clickCancelledByWindowChange: "Nothing was clicked: the front window may have changed or may be covered"
        case .dragEndedByWindowChange: "Drag ended: the front window may have changed or may be covered"
        case .dragEndedByMouse: "Drag ended: the pointer was moved by hand"
        case .keyClash(.scrollAndClick): "Free Mode closed: scroll and button keys were pressed together"
        case .keyClash(.scrollAndDrag): "Free Mode closed: scroll and drag keys were pressed together"
        case .pointerOnOtherDisplay: "Free Mode closed: the pointer is on another display"
        case .pointerDidNotMove: "The pointer did not move: an app may hold it, or this Mac is very busy"
        case .clickWasCutShort: "Not all clicks were made: check the result before you try again"
        case .dragIsUncertain: "Drag ended: macOS did not confirm the move, so check where the item is"
        }
    }
}
