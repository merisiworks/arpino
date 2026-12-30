/// The keys that act in the grid and in Quick Mode.
public typealias ActionKeys = KeyAssignments<ActionCommand>

public enum ActionCommand: String, KeyJob {
    // These click at once, whatever is selected.
    case click, doubleClick, rightClick, middleClick
    /// Does the selected action.
    case confirm
    // These change the selected action.
    case nextAction, nextButton, nextClickCount

    public var settingsPlace: SettingsPlace { SettingsPlace("actions").appending(rawValue) }

    /// What a click key does. Nil for the other keys.
    public var clickSelection: PointerSelection? {
        switch self {
        case .click: .default
        case .doubleClick: PointerSelection(clickCount: .two)
        case .rightClick: PointerSelection(button: .secondary)
        case .middleClick: PointerSelection(button: .middle)
        case .confirm, .nextAction, .nextButton, .nextClickCount: nil
        }
    }
}

extension ActionKeys {
    /// The key that does the selected action during a search by name, where letters and digits are text. If the click
    /// key and the confirm key both type one, that is Return, whatever else it does.
    var confirmInSearch: String {
        let areText = [self[.click], self[.confirm]].allSatisfy { QuickModeSearch.belongsToSearch($0) }
        return areText ? "Return" : self[.confirm]
    }
}

/// The key that picks up an item and drops it.
public struct DragControl: Equatable, Sendable {
    public enum Gesture: String, CaseIterable, Sendable {
        /// Tap to pick up, and tap to drop.
        case toggle
        /// Hold to carry, and release to drop.
        case hold
    }

    public var key: String
    public var gesture: Gesture

    public init(key: String, gesture: Gesture) {
        self.key = key
        self.gesture = gesture
    }
}
