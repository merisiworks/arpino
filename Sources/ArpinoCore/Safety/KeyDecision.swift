import Foundation

// What the kernel makes of a key.

// MARK: Presses that the kernel can recognize again

/// One press of a held key. The number is new for each press, so a later press of the same key is never taken for this
/// one.
struct HeldPress: Hashable, Sendable {
    let key: String
    let revision: UInt64
}

/// One press of the confirm key or of a click key. It clicks on release, with the action and the modifiers of its
/// press.
public struct ClickKeyPress: Equatable, Sendable {
    let key: String
    /// Nil for the confirm key, which does the selected action.
    let selection: PointerSelection?
    let modifiers: Set<KeyModifier>
}

/// One press of the drag key. Its drag, the move to the item and its release all belong to this press.
struct DragKeyPress: Equatable, Sendable {
    let identity = UUID()
    let session: SessionToken
    let control: DragControl
    let modifiers: Set<KeyModifier>
}

/// One release of a grid key that chose a control. It allows a single move of the pointer to that control, and no
/// click.
public struct GuidedMoveRelease: Equatable, Sendable {
    let identity: UUID
    let session: SessionToken
}

// MARK: The decision

public enum KeyRouting: Equatable, Sendable {
    /// The front app gets the key as usual.
    case passThrough
    /// Arpino keeps the key.
    case consume
}

/// What a key event asks the runtime to do.
enum KeyIntent: Equatable, Sendable {
    case none
    /// The shortcut of this mode. It means the same in every mode.
    case openMode(SessionMode)
    case selectionKey(String)
    case selectionKeyRelease(String)
    /// A key that types during a search by name.
    case nameKey(String, Set<KeyModifier>)
    case displayCycle(DisplayCycleDirection)
    case undo
    case cycleAction
    case cycleButton
    case cycleClickCount
    /// Tab. It can also be the repeat key. The runtime knows whether there is a click to repeat.
    case cycleGuidedCandidate(reverse: Bool)
    case repeatKeyPressed
    case repeatKeyReleased
    case toggleContinuousGrid
    case enterFreeMode
    case returnToGridMode
    case freeModeDirection(Direction, isHeld: Bool)
    case freeModeScrollDirection(Direction, isHeld: Bool)
    case freeModeButton(PointerButton, isHeld: Bool)
    case freeModeSpeed(FreeModeSpeedModifier, isHeld: Bool)
    case clickKeyPressed(ClickKeyPress)
    case clickKeyReleased(ClickKeyPress)
    case dragKeyPressed(DragKeyPress)
    case dragKeyReleased(DragKeyPress)
    /// Look for a control near the selection.
    case assistQuery
    /// Moves the chosen spot by so many steps.
    case nudge(Direction, steps: Int)
    case cancel
}

struct KeyDecision: Equatable, Sendable {
    let routing: KeyRouting
    var intent = KeyIntent.none
    var guidedMoveRelease: GuidedMoveRelease?
    /// The hold that this press began. The runtime acts on the press only while it is current.
    var heldPress: HeldPress?
    /// The number of the latest input when the kernel decided. The lines of a scroll key keep it, and their last check
    /// refuses them if a button key came later. Nil in a decision that the kernel did not make.
    var routedAt: UInt64?

    static let passThrough = KeyDecision(routing: .passThrough)

    /// Arpino keeps the key. Without an intent, the key does nothing.
    static func consume(_ intent: KeyIntent = .none) -> KeyDecision {
        KeyDecision(routing: .consume, intent: intent)
    }

    func carrying(_ press: HeldPress) -> KeyDecision {
        var decision = self
        decision.heldPress = press
        return decision
    }

    func routed(at revision: UInt64) -> KeyDecision {
        var decision = self
        decision.routedAt = revision
        return decision
    }

    /// Two decisions are equal if the same thing happens to the key.
    static func == (lhs: KeyDecision, rhs: KeyDecision) -> Bool {
        lhs.routing == rhs.routing && lhs.intent == rhs.intent
    }
}

/// The keys that closed Free Mode, because they cannot be held together. The app only shows this to the person.
public enum FreeModeKeyClash: Equatable, Sendable {
    /// A scroll key and a mouse-button key.
    case scrollAndClick
    /// A scroll key and the drag key.
    case scrollAndDrag
}
