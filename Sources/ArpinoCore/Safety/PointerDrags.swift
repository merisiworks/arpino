import Foundation

// A drag is a press, some moves and a release. The runtime asks for each of them, and the kernel ties them together.

/// Names one drag. Only the kernel makes one, and the runtime gets it when the button is down
/// (`PointerDragOutcome.held`). Every later step must name it.
public struct PointerDragOwner: Equatable, Sendable {
    let identity: UUID
    public let session: SessionToken
    public let button: PointerButton
    /// Every event of the drag carries them, until the button is up.
    public let modifiers: Set<KeyModifier>
    /// The drag key picks something up. That is no click, however soon it comes after one.
    public let isPickup: Bool
    public let generations: PointerEffectGenerations

    init(
        session: SessionToken, button: PointerButton, modifiers: Set<KeyModifier> = [], isPickup: Bool = false,
        generations: PointerEffectGenerations
    ) {
        identity = UUID()
        self.session = session
        self.button = button
        self.modifiers = modifiers
        self.isPickup = isPickup
        self.generations = generations
    }
}

enum PointerDragOperation: Equatable, Sendable {
    /// A mouse-button key presses where the pointer was when the key went down, or at nil where the pointer is now. The
    /// kernel knows itself where the drag key picks something up.
    case begin(button: PointerButton, modifiers: Set<KeyModifier> = [], place: DesktopPoint? = nil)
    /// `from` is where the way of this step begins. At nil, it goes on where the last step has ended. Some apps take
    /// the pointer back after each move, for example while the person turns a knob. They read only this distance.
    case move(owner: PointerDragOwner, from: DesktopPoint? = nil, target: DesktopPoint)
    case release(owner: PointerDragOwner)

    var isPress: Bool { if case .begin = self { true } else { false } }
    var isMove: Bool { if case .move = self { true } else { false } }
    var isRelease: Bool { if case .release = self { true } else { false } }
}

struct PointerDragRequest: Equatable, Sendable {
    let session: SessionToken
    let generations: PointerEffectGenerations
    let operation: PointerDragOperation
}

enum PointerDragOutcome: Equatable, Sendable {
    case held(PointerDragOwner)
    case moved(PointerDragOwner)
    case released(PointerDragOwner)
    /// The keys alone refused this step. Nothing was posted. After a move, the drag goes on. After a press, the button
    /// is up, and the press can be asked for again as soon as the release of its key has come.
    case withheld(PointerDragOwner)
    /// Refused before macOS got anything.
    case rejected(PointerEffectRejection)
    /// The drag is over, and its button is up.
    case failedAndCleaned
    /// The drag is over, and its button may still be down.
    case cleanupUncertain
}

struct PointerDragAcknowledgement: Equatable, Sendable {
    let request: PointerDragRequest
    let outcome: PointerDragOutcome
    /// The step was a move, and nobody can say whether it has arrived.
    var moveIsUncertain = false
}

public enum PointerDragPrimitive: Equatable, Sendable {
    case buttonDown
    case move(to: DesktopPoint)
    case buttonUp
}
