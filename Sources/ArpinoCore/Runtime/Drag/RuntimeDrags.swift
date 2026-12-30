import Foundation

// A drag: a key holds a mouse button down while the pointer moves.

// MARK: The button

/// The button that a mouse-button key of Free Mode or the drag key holds down.
final class ButtonDrag {
    let button: PointerButton
    /// The press of the mouse-button key. Nil if the drag key drags.
    let press: HeldPress?
    let modifiers: Set<KeyModifier>
    /// Where the pointer was when that key went down. Nil if macOS did not say it: then the button goes down where the
    /// pointer is. Also nil for the drag key.
    let place: DesktopPoint?
    /// The button may go down only on that. Nil if it presses whatever is there, and once it is down.
    var chosen: ChosenTarget?
    /// Set once the button is down.
    var owner: PointerDragOwner?
    /// The step that is on its way to macOS.
    var step: DragStep?
    /// The button goes up as soon as the step before has ended.
    var releaseRequested = false

    init(
        _ button: PointerButton, press: HeldPress? = nil, modifiers: Set<KeyModifier>, place: DesktopPoint? = nil,
        chosen: ChosenTarget? = nil
    ) {
        self.button = button
        self.press = press
        self.modifiers = modifiers
        self.place = place
        self.chosen = chosen
    }
}

/// The press, one move or the release of a drag, on its way to macOS.
struct DragStep: Sendable {
    let request: PointerDragRequest
    let permit: OutputPermit
    /// The held keys that the step depends on. The kernel asks them itself: if they refuse a move, the drag goes on.
    let heldInput: RuntimeHeldInputAuthorization?
    /// Where the pointer is then, for the window that the drag belongs to.
    let point: DesktopPoint?
}

/// The points that the drag key's drag goes through, so that every app notices it.
enum DragPath {
    /// Three small moves after the press, because most apps begin a drag only when the pointer has moved a little. They
    /// go in a direction in which the frame has room. Nil if it has none.
    static func pickup(from item: DesktopPoint, in frame: DesktopRect) -> [DesktopPoint]? {
        guard let start = frame.wholePoint(nearest: item) else { return nil }
        let right = start.x - frame.x <= frame.maxX - start.x ? 1.0 : -1.0
        let down = start.y - frame.y <= frame.maxY - start.y ? 1.0 : -1.0
        return [(right, 0), (-right, 0), (0, down), (0, -down)].lazy.map { x, y in
            [2.0, 4.0, 8.0].map { DesktopPoint(x: start.x + x * $0, y: start.y + y * $0) }
        }.first { points in
            points.allSatisfy { frame.wholePoint(nearest: $0) == $0 }
        }
    }

    /// First almost to the destination, then to it. Some apps begin the drag only on the long way. The last small move
    /// then still tells them where the item is before it drops.
    static func arrival(at destination: DesktopPoint, from point: DesktopPoint) -> [DesktopPoint] {
        let x = point.x - destination.x, y = point.y - destination.y
        let distance = max(abs(x), abs(y))
        guard distance > 1 else { return [destination] }
        return [DesktopPoint(x: destination.x + x / distance, y: destination.y + y / distance), destination]
    }
}

// MARK: The drag key

/// The drag key's drag: choose an item, pick it up, choose where it goes, drop it.
///
/// The item needs some time for each way, but the person never has to wait for it. The keys only note what comes next,
/// and the item follows. So the result is the same however fast the keys come.
final class KeyDrag {
    enum Phase: Equatable {
        case choosingItem
        case itemChosen
        /// The pointer goes to the item.
        case movingToItem
        /// The button goes down, and a few small moves follow.
        case pickingUp
        /// The item is held. After a short pause, it goes back from the last small move to its place.
        case goingBack
        /// The item is held. It rests, or the keys of Free Mode move it.
        case holding
        /// The item goes to a place that was chosen in the grid.
        case movingItem
        case dropping
    }

    /// What a tap of the drag key does. It acts when the key comes up.
    enum Tap { case pickUp, drop }

    /// What the letters of the grid choose.
    enum Choice { case item, destination }

    let control: DragControl
    /// The M key can switch to Free Mode once the item is picked up.
    let offersFreeMode: Bool
    var phase = Phase.choosingItem
    /// The last letter of a choice, until the chosen spot is taken as the item or as a destination.
    var openChoice: String?
    var item: DesktopPoint?
    /// The item is a control that Arpino has found, or what was chosen before Free Mode. Nil for a mere place, and once
    /// the item is held.
    var chosen: ChosenTarget?
    /// The modifiers of the press that picks the item up.
    var modifiers: Set<KeyModifier> = []
    /// Set while the key is down for a tap.
    var tap: Tap?
    /// The press that holds the item, if the drag key must stay down for that.
    var holdPress: DragKeyPress?
    /// Where the pointer still has to go, for the pickup or to the next destination.
    var path: [DesktopPoint] = []
    /// Where the last move ended.
    var lastPoint: DesktopPoint?
    /// The app has had time to see the small moves of the pickup.
    var pauseIsOver = false
    static let pauseNanoseconds: UInt64 = 50_000_000

    // What comes next
    /// The places that the item still has to go to, oldest first.
    var destinations: [Destination] = []
    enum Destination {
        case place(DesktopPoint)
        /// So many steps of the arrow keys from where the item is by then. The keys of Free Mode still moved it when
        /// the first of these steps came.
        case steps([ArrowStep])
    }
    /// The item drops as soon as it has been to all of them.
    var dropsNext = false
    /// The spot that the grid shows is the item or a destination already, so the next letter begins a new choice.
    var choiceIsTaken = false
    /// The overlay is out of date. It waits for the step that is on its way, because that step belongs to the frame on
    /// screen.
    var needsFrame = false

    init(control: DragControl, offersFreeMode: Bool) {
        self.control = control
        self.offersFreeMode = offersFreeMode
    }

    var mustStayDown: Bool { control.gesture == .hold }

    /// The steps follow by themselves now, without another key.
    var isMoving: Bool {
        switch phase {
        case .movingToItem, .pickingUp, .goingBack, .movingItem, .dropping: true
        case .choosingItem, .itemChosen, .holding: false
        }
    }

    /// Where the pointer goes or acts next. Nil while the keys decide that.
    var nextPlace: DesktopPoint? {
        switch phase {
        case .choosingItem, .goingBack, .holding: nil
        case .itemChosen, .movingToItem, .pickingUp: item
        case .movingItem: path.last
        case .dropping: lastPoint
        }
    }

    /// Where the item is once it has been everywhere so far. `step` is the one that is on its way now. Nil if nobody
    /// knows that yet.
    func lastPlace(after step: DragStep?) -> DesktopPoint? {
        switch destinations.last {
        case .place(let point): return point
        case .steps: return nil
        case nil: break
        }
        return switch phase {
        // The small moves of a pickup lead back to the place of the item.
        case .choosingItem, .itemChosen, .movingToItem, .pickingUp, .goingBack: item
        case .holding, .movingItem, .dropping: path.last ?? step?.point ?? lastPoint
        }
    }

    var hasPickedUp: Bool {
        switch phase {
        case .choosingItem, .itemChosen, .movingToItem, .pickingUp: false
        case .goingBack, .holding, .movingItem, .dropping: true
        }
    }

    /// Nil once the person has asked for the drop.
    var choice: Choice? {
        if dropsNext || tap == .drop { return nil }
        return switch phase {
        case .choosingItem: .item
        case .itemChosen: tap == nil ? .item : .destination
        case .movingToItem, .pickingUp, .goingBack, .holding, .movingItem: .destination
        case .dropping: nil
        }
    }

    /// - Parameter hasChoice: Whether the keys of the grid have chosen something.
    func status(isSteering: Bool, hasChoice: Bool) -> [OverlayStatusFragment] {
        let key = KeyLegends.name(of: control.key)
        let release = OverlayStatusFragment.state("Escape releases it here")
        switch phase {
        case .choosingItem:
            return [.state("Drag"), .state("Choose the item"), .close()]
        case .itemChosen where tap != nil:
            return [.state("Item selected"), .state("Release \(key) to pick it up"), .close()]
        case .itemChosen:
            return [
                .state("Item selected"), .instruction("\(mustStayDown ? "Hold" : "Tap") \(key) to pick it up"),
                .close(),
            ]
        case .movingToItem:
            return [.state("Moving to the item"), .close()]
        case .pickingUp:
            return [.state("Picking up the item"), release]
        case .goingBack, .holding:
            // Letting go of the key drops the item, so that is state and not a hint.
            let place = hasChoice && !choiceIsTaken ? "at the mark" : "here"
            let drop: OverlayStatusFragment = mustStayDown || tap == .drop
                ? .state("Release \(key) to drop it \(place)") : .instruction("Tap \(key) to drop it \(place)")
            let freeMode = offersFreeMode ? ", or \(KeyLegends.name(of: GridKeys.freeMode)) for Free Mode" : ""
            let next = isSteering
                ? "\(KeyLegends.name(of: GridKeys.backToGrid)) for the grid" : "Choose the destination\(freeMode)"
            return [.state("Holding the item"), drop, .instruction(next), release]
        case .movingItem where !dropsNext:
            return [.state("Moving the item"), release]
        case .movingItem, .dropping:
            return [.state("Dropping the item")]
        }
    }
}
