import Testing
@testable import ArpinoCore

// What the tests of clicks and drags share.

/// What macOS gets, as a test says it: `#expect(stage.pointer.primitives == .click(.secondary, at: spot))`.
extension [PointerEffectPrimitive] {
    /// A click where the pointer is. For a double click, the button goes down and up twice.
    static func click(_ button: PointerButton = .primary, count: Int = 1) -> [PointerEffectPrimitive] {
        (0..<count).flatMap { _ in [PointerEffectPrimitive.buttonDown(button), .buttonUp(button)] }
    }

    /// The pointer goes to a point and clicks there.
    static func click(
        _ button: PointerButton = .primary, count: Int = 1, at point: DesktopPoint
    ) -> [PointerEffectPrimitive] {
        [.move(to: point)] + click(button, count: count)
    }
}

extension RuntimeStage {
    /// From now on, the overlay shows its frames only after `showFrames()`.
    func holdFrames() { screen.holdAnswers() }

    /// The overlay says that all its frames are on screen, and from now on it says so at once again.
    func showFrames() {
        screen.answerAtOnce()
        screen.answerAll()
        settle()
    }

    /// The name of the drag that is under way. The app's pointer output has it, too.
    var dragOwner: PointerDragOwner? { kernel.lock.withLock { kernel.dragLifecycle?.owner } }
}

extension FakePointer {
    /// Runs the action once, when the event with this number gets to this moment. The next event has the number 0.
    func once(
        _ moment: Moment, ofEvent number: Int, sourceLocation: SourceLocation = #_sourceLocation,
        _ action: @escaping @Sendable () -> Void
    ) {
        let count = Locked(0)
        once(moment, of: { _ in count.update { $0 += 1; return $0 } == number + 1 }, sourceLocation: sourceLocation,
             action)
    }
}

extension RuntimeSettings {
    /// As `steady`, but the drag key must stay down as long as it holds the item.
    static let steadyHold = try! testing(["freeMode.easeInMilliseconds": 0, "drag.gesture": "hold"])
}

/// The ways to hold an item: with a button key of Free Mode, or with the drag key in the grid or in Free Mode.
enum DragKind: CaseIterable {
    case buttonKey, toggle, toggleInFreeMode, hold, holdInFreeMode

    /// Those that hold the item only as long as their key is down.
    static let withHeldKey = [DragKind.buttonKey, .hold, .holdInFreeMode]
    static let withDragKey = [DragKind.toggle, .toggleInFreeMode, .hold, .holdInFreeMode]

    var isHeld: Bool { Self.withHeldKey.contains(self) }
    var key: String { self == .buttonKey ? "Space" : "U" }
    var settings: RuntimeSettings { self == .hold || self == .holdInFreeMode ? .steadyHold : .steady }

    /// A stage on which the person holds an item in this way. Nothing moves. Only the shortcuts come from `other`.
    func begin(_ other: RuntimeSettings = .testing) -> RuntimeStage {
        let stage = pickUp(other)
        // The drag key takes the item back to its place after a pause.
        if self != .buttonKey { stage.advance(by: .milliseconds(50)) }
        return stage
    }

    /// Only the way to the item, the press and the small moves. The pause after them has just begun.
    func pickUp(_ other: RuntimeSettings = .testing) -> RuntimeStage {
        let stage = RuntimeStage(settings.with(\.shortcuts, other.shortcuts))
        switch self {
        case .toggle, .hold:
            stage.openGrid()
            stage.tap("U", "A", "Y", "H")
        case .buttonKey, .toggleInFreeMode, .holdInFreeMode:
            stage.openFreeMode()
        }
        stage.press(key)
        if self == .toggle || self == .toggleInFreeMode { stage.release(key) }
        return stage
    }
}

/// The button keys of Free Mode in the default settings.
enum ButtonKey: String, CaseIterable {
    case primary = "Space"
    case secondary = "R"
    case middle = "E"
    case back = "Q"
    case forward = "F"

    var button: PointerButton {
        switch self {
        case .primary: .primary
        case .secondary: .secondary
        case .middle: .middle
        case .back: .back
        case .forward: .forward
        }
    }
}

/// One event out of a click or a drag. A test stops the click or the drag there.
enum ClickStep: CaseIterable {
    /// A double click in the grid.
    case moveToSpot, firstPress, firstRelease, secondPress
    /// Return in Free Mode.
    case pressOfReturn, releaseOfReturn
    /// A button key of Free Mode that drags.
    case press, move, release
    /// The drag key in the grid picks an item up, takes it to a destination and drops it in the middle of a row.
    case moveToItem, pickup, smallMove, destination, wayToTheDrop, drop

    /// How many events come before this one.
    private var number: Int {
        switch self {
        case .moveToSpot, .pressOfReturn, .press, .moveToItem: 0
        case .firstPress, .releaseOfReturn, .move, .pickup: 1
        case .firstRelease, .release, .smallMove: 2
        case .secondPress: 3
        // A pickup has five events, and each way after it has two.
        case .destination: 5
        case .wayToTheDrop: 7
        case .drop: 9
        }
    }

    /// Makes the whole click or drag on a stage of its own. The action runs once, when this event gets to this moment.
    func make(
        at moment: FakePointer.Moment = .posted, _ action: @escaping @Sendable (RuntimeStage) -> Void = { _ in }
    ) -> RuntimeStage {
        let stage = RuntimeStage(.steady)
        stage.pointer.once(moment, ofEvent: number) { action(stage) }
        switch self {
        case .moveToSpot, .firstPress, .firstRelease, .secondPress:
            stage.openGrid()
            stage.tap("A", "Z")
        case .pressOfReturn, .releaseOfReturn:
            stage.openFreeMode()
            stage.tap("Return")
        case .press, .move, .release:
            stage.openFreeMode()
            stage.press("Space")
            stage.press("D")
            stage.advance(by: .milliseconds(10))
            stage.release("D")
            stage.release("Space")
        case .moveToItem, .pickup, .smallMove, .destination, .wayToTheDrop, .drop:
            stage.openGrid()
            stage.tap("U", "A", "Y", "H", "U")
            stage.tap("A", "S", "D")
            stage.tap("S", "U")
        }
        return stage
    }

    /// What macOS gets before this event if nothing goes wrong.
    var eventsBefore: [PointerEffectPrimitive] { Array(make().pointer.primitives.prefix(number)) }
    /// The same with this event.
    var eventsThrough: [PointerEffectPrimitive] { Array(make().pointer.primitives.prefix(number + 1)) }
}

extension [PointerEffectPrimitive] {
    /// These events, and the release of the button if they leave it down.
    var withRelease: [PointerEffectPrimitive] {
        last { $0.isPress || $0.isRelease } == .buttonDown(.primary) ? self + [.buttonUp(.primary)] : self
    }
}
