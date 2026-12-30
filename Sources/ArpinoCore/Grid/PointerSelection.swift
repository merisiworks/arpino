/// The action that the confirm key and the last grid key perform. The person changes it with the action, button and
/// count keys.
public struct PointerSelection: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case click
        /// Takes the pointer to the target and presses no button.
        case move
    }

    public let kind: Kind
    /// The button and count of a click. They wait here while a move is selected.
    public let button: PointerButton
    let clickCount: PointerClickCount

    public init(kind: Kind = .click, button: PointerButton = .primary, clickCount: PointerClickCount = .one) {
        self.kind = kind
        self.button = button
        self.clickCount = clickCount
    }

    public static let `default` = PointerSelection()

    public var action: PointerAction {
        switch kind {
        case .click: .click(button, clickCount)
        case .move: .move
        }
    }

    /// What the action key, the button key or the count key makes of this. Nil if the key changes nothing.
    func changed(by event: GridEvent) -> PointerSelection? {
        switch (event, kind) {
        case (.cycleAction, .click): PointerSelection(kind: .move, button: button, clickCount: clickCount)
        case (.cycleAction, .move): PointerSelection(kind: .click, button: button, clickCount: clickCount)
        // A move has no button and no count. If their keys changed something that nobody sees, the next click would
        // surprise.
        case (.cycleButton, .click): PointerSelection(kind: kind, button: button.next, clickCount: clickCount)
        case (.cycleClickCount, .click): PointerSelection(kind: kind, button: button, clickCount: clickCount.next)
        default: nil
        }
    }
}

private extension CaseIterable where Self: Equatable, AllCases == [Self] {
    /// The case after this one. The first follows the last.
    var next: Self {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// What one confirmation does at its target.
public enum PointerAction: Equatable, Sendable {
    /// Takes the pointer to the target and presses no button.
    case move
    case click(PointerButton, PointerClickCount)

    static let primaryClick = PointerAction.click(.primary, .one)

    /// The words for this action on the overlay and for VoiceOver.
    public var name: String {
        switch self {
        case .move: "Move"
        case .click(.primary, .one): "Click"
        case .click(.primary, .two): "Double-click"
        case .click(.primary, .three): "Triple-click"
        case .click(.secondary, .one): "Right-click"
        case .click(.middle, .one): "Middle-click"
        case .click(let button, .one): "\(button.name) button"
        case .click(let button, .two): "\(button.name) double-click"
        case .click(let button, .three): "\(button.name) triple-click"
        }
    }
}
