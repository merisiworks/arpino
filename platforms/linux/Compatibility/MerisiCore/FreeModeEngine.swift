import Foundation

/// The four directional controls available during D5a's preview-only Free
/// Mode. They deliberately describe intent, never movement or output.
public enum FreeModeDirection: CaseIterable, Hashable, Sendable {
    case up
    case down
    case left
    case right
}

/// The four preview-only scroll directions available during D5b.
public enum FreeModeScrollDirection: CaseIterable, Hashable, Sendable {
    case up
    case down
    case left
    case right
}

/// Closed preview identity for D5c. It is intentionally not PointerButton so
/// no preview state can be mistaken for a posted native button.
public enum FreeModeButton: CaseIterable, Hashable, Sendable {
    case primary
    case secondary
    case middle
    case back
    case forward
}

/// A completed, execution-free Free Mode button gesture. This records only
/// closed button identity and intent; it neither posts nor proves any native
/// button or drag output.
public enum FreeModeButtonGestureIntent: Equatable, Sendable {
    case click(FreeModeButton)
    case drag(FreeModeButton)
}

public enum FreeModeSpeedClass: CaseIterable, Equatable, Sendable {
    case base
    case slow
    case fast2
    case fast4
    case fast8
}

public enum FreeModeSpeedModifier: CaseIterable, Hashable, Sendable {
    case slow
    case fast2
    case fast4
    case fast8
}

/// The configured, non-ticking auto-off state exposed through Free Mode's
/// preview and accessibility surfaces. Runtime owns the deadline itself, so
/// presentation never carries timing telemetry.
public enum FreeModeAutoOffState: Equatable, Sendable {
    case disabled
    case afterInactivity(seconds: Double)

    public var statusText: String {
        switch self {
        case .disabled:
            return "Auto-off disabled"
        case .afterInactivity(let seconds):
            guard seconds.rounded() == seconds else {
                return "Auto-off enabled"
            }
            return "Auto-off after \(Int(seconds)) seconds inactivity"
        }
    }
}

/// The portable Free Mode inactivity setting. The schema supplies a finite
/// value from zero through 3,600 seconds; zero deliberately disables only this
/// deadline.
public struct FreeModeAutoOffConfiguration: Equatable, Sendable {
    public let autoOffSeconds: Double
    public let inactivityNanoseconds: UInt64?

    public init(autoOffSeconds: Double) {
        guard autoOffSeconds.isFinite, autoOffSeconds > 0 else {
            self.autoOffSeconds = 0
            inactivityNanoseconds = nil
            return
        }

        self.autoOffSeconds = autoOffSeconds
        let rawNanoseconds = autoOffSeconds * 1_000_000_000
        if rawNanoseconds >= Double(UInt64.max) {
            inactivityNanoseconds = .max
        } else {
            inactivityNanoseconds = max(
                1,
                UInt64(rawNanoseconds.rounded(.up))
            )
        }
    }

    public static let macOSDefault = FreeModeAutoOffConfiguration(
        autoOffSeconds: 10
    )

    public var presentationState: FreeModeAutoOffState {
        inactivityNanoseconds == nil
            ? .disabled
            : .afterInactivity(seconds: autoOffSeconds)
    }
}

/// A revisioned deadline. Renewals produce a distinct value so queued callback
/// closures cannot expire a more-recent interaction.
public struct FreeModeAutoOffDeadline: Equatable, Sendable {
    fileprivate let id: UUID
    public let deadlineNanoseconds: UInt64
}

/// Pure Free Mode deadline reducer. AppRuntime supplies monotonic time and
/// separately verifies the current session before acting on its result.
public struct FreeModeAutoOffEngine: Sendable {
    private let configuration: FreeModeAutoOffConfiguration
    private var currentDeadline: FreeModeAutoOffDeadline?

    public init(configuration: FreeModeAutoOffConfiguration) {
        self.configuration = configuration
    }

    public mutating func begin(
        atNanoseconds nowNanoseconds: UInt64
    ) -> FreeModeAutoOffDeadline? {
        renew(atNanoseconds: nowNanoseconds)
    }

    public mutating func renew(
        atNanoseconds nowNanoseconds: UInt64
    ) -> FreeModeAutoOffDeadline? {
        guard let interval = configuration.inactivityNanoseconds else {
            currentDeadline = nil
            return nil
        }
        let (deadlineNanoseconds, overflowed) =
            nowNanoseconds.addingReportingOverflow(interval)
        let deadline = FreeModeAutoOffDeadline(
            id: UUID(),
            deadlineNanoseconds: overflowed ? .max : deadlineNanoseconds
        )
        currentDeadline = deadline
        return deadline
    }

    public func remainingNanoseconds(
        until deadline: FreeModeAutoOffDeadline,
        atNanoseconds nowNanoseconds: UInt64
    ) -> UInt64? {
        guard currentDeadline == deadline else { return nil }
        return nowNanoseconds >= deadline.deadlineNanoseconds
            ? 0
            : deadline.deadlineNanoseconds - nowNanoseconds
    }
}

/// A closed, displayable direction result. Opposing keys cancel their axis;
/// perpendicular keys combine into one of the four diagonal previews.
public enum FreeModeVector: CaseIterable, Equatable, Sendable {
    case up
    case down
    case left
    case right
    case upLeft
    case upRight
    case downLeft
    case downRight
}

public enum FreeModeScrollVector: CaseIterable, Equatable, Sendable {
    case up
    case down
    case left
    case right
    case upLeft
    case upRight
    case downLeft
    case downRight
}

/// The configured scrolling fidelity class. It is presentation-only: it does
/// not request, post, or imply a native scroll event or numeric delta.
public enum FreeModeScrollPreviewClass: Equatable, Sendable {
    case continuous
}

/// One closed, execution-free projection of the applicable Free Mode preview.
/// Each case carries only the values that apply; pending drag is distinct from
/// a pending button when movement is also being previewed.
public enum FreeModePreviewIntent: Equatable, Sendable {
    case neutral
    case movement(direction: FreeModeVector, speed: FreeModeSpeedClass)
    case scroll(
        direction: FreeModeScrollVector,
        scrollClass: FreeModeScrollPreviewClass
    )
    case movementAndScroll(
        direction: FreeModeVector,
        speed: FreeModeSpeedClass,
        scrollDirection: FreeModeScrollVector,
        scrollClass: FreeModeScrollPreviewClass
    )
    case pendingButton(FreeModeButton)
    case pendingButtonAndScroll(
        button: FreeModeButton,
        scrollDirection: FreeModeScrollVector,
        scrollClass: FreeModeScrollPreviewClass
    )
    case pendingDrag(
        button: FreeModeButton,
        direction: FreeModeVector,
        speed: FreeModeSpeedClass
    )
    case pendingDragAndScroll(
        button: FreeModeButton,
        direction: FreeModeVector,
        speed: FreeModeSpeedClass,
        scrollDirection: FreeModeScrollVector,
        scrollClass: FreeModeScrollPreviewClass
    )

    /// The cardinal movement directions represented by this intent. Opposed
    /// input that resolves to neutral deliberately produces an empty set.
    public var movementDirections: Set<FreeModeDirection> {
        guard let direction = movementDirection else { return [] }
        return switch direction {
        case .up: [.up]
        case .down: [.down]
        case .left: [.left]
        case .right: [.right]
        case .upLeft: [.up, .left]
        case .upRight: [.up, .right]
        case .downLeft: [.down, .left]
        case .downRight: [.down, .right]
        }
    }

    /// The cardinal scrolling directions represented by this intent.
    public var scrollDirections: Set<FreeModeScrollDirection> {
        guard let direction = scrollDirection else { return [] }
        return switch direction {
        case .up: [.up]
        case .down: [.down]
        case .left: [.left]
        case .right: [.right]
        case .upLeft: [.up, .left]
        case .upRight: [.up, .right]
        case .downLeft: [.down, .left]
        case .downRight: [.down, .right]
        }
    }

    private var movementDirection: FreeModeVector? {
        switch self {
        case .movement(let direction, _),
             .movementAndScroll(let direction, _, _, _),
             .pendingDrag(_, let direction, _),
             .pendingDragAndScroll(_, let direction, _, _, _):
            direction
        case .neutral, .scroll, .pendingButton, .pendingButtonAndScroll:
            nil
        }
    }

    private var scrollDirection: FreeModeScrollVector? {
        switch self {
        case .scroll(let direction, _),
             .movementAndScroll(_, _, let direction, _),
             .pendingButtonAndScroll(_, let direction, _),
             .pendingDragAndScroll(_, _, _, let direction, _):
            direction
        case .neutral, .movement, .pendingButton, .pendingDrag:
            nil
        }
    }
}

/// Immutable Free Mode state carried through runtime and presentation.
/// It contains no cursor position, velocity, button, scrolling, or output
/// information because D5a does not move or arm the system pointer.
public struct FreeModeSnapshot: Equatable, Sendable {
    public let isActive: Bool
    public let heldDirections: Set<FreeModeDirection>
    public let direction: FreeModeVector?
    public let heldScrollDirections: Set<FreeModeScrollDirection>
    public let scrollDirection: FreeModeScrollVector?
    public let pendingButton: FreeModeButton?
    public let heldSpeedModifiers: Set<FreeModeSpeedModifier>
    public let speedClass: FreeModeSpeedClass
    public let autoOffState: FreeModeAutoOffState
    /// The configured movement keys, for the on-screen hint.
    public let movementKeysLabel: String?

    public init(
        isActive: Bool,
        heldDirections: Set<FreeModeDirection>,
        direction: FreeModeVector?,
        heldScrollDirections: Set<FreeModeScrollDirection>,
        scrollDirection: FreeModeScrollVector?,
        pendingButton: FreeModeButton?,
        heldSpeedModifiers: Set<FreeModeSpeedModifier> = [],
        speedClass: FreeModeSpeedClass = .base,
        autoOffState: FreeModeAutoOffState = .disabled,
        movementKeysLabel: String? = nil
    ) {
        self.isActive = isActive
        self.heldDirections = heldDirections
        self.direction = direction
        self.heldScrollDirections = heldScrollDirections
        self.scrollDirection = scrollDirection
        self.pendingButton = pendingButton
        self.heldSpeedModifiers = heldSpeedModifiers
        self.speedClass = speedClass
        self.autoOffState = autoOffState
        self.movementKeysLabel = movementKeysLabel
    }

    public func withMovementKeys(_ label: String?) -> FreeModeSnapshot {
        FreeModeSnapshot(
            isActive: isActive,
            heldDirections: heldDirections,
            direction: direction,
            heldScrollDirections: heldScrollDirections,
            scrollDirection: scrollDirection,
            pendingButton: pendingButton,
            heldSpeedModifiers: heldSpeedModifiers,
            speedClass: speedClass,
            autoOffState: autoOffState,
            movementKeysLabel: label
        )
    }

    public func withAutoOffState(
        _ autoOffState: FreeModeAutoOffState
    ) -> FreeModeSnapshot {
        FreeModeSnapshot(
            isActive: isActive,
            heldDirections: heldDirections,
            direction: direction,
            heldScrollDirections: heldScrollDirections,
            scrollDirection: scrollDirection,
            pendingButton: pendingButton,
            heldSpeedModifiers: heldSpeedModifiers,
            speedClass: speedClass,
            autoOffState: autoOffState,
            movementKeysLabel: movementKeysLabel
        )
    }

    /// The sole typed presentation intent derived from this accepted snapshot.
    /// Inactive snapshots intentionally have no preview intent.
    public var previewIntent: FreeModePreviewIntent? {
        guard isActive else { return nil }
        return switch (pendingButton, direction, scrollDirection) {
        case (nil, nil, nil):
            .neutral
        case (nil, let direction?, nil):
            .movement(direction: direction, speed: speedClass)
        case (nil, nil, let scrollDirection?):
            .scroll(direction: scrollDirection, scrollClass: .continuous)
        case (nil, let direction?, let scrollDirection?):
            .movementAndScroll(
                direction: direction,
                speed: speedClass,
                scrollDirection: scrollDirection,
                scrollClass: .continuous
            )
        case (let button?, nil, nil):
            .pendingButton(button)
        case (let button?, nil, let scrollDirection?):
            .pendingButtonAndScroll(
                button: button,
                scrollDirection: scrollDirection,
                scrollClass: .continuous
            )
        case (let button?, let direction?, nil):
            .pendingDrag(
                button: button,
                direction: direction,
                speed: speedClass
            )
        case (let button?, let direction?, let scrollDirection?):
            .pendingDragAndScroll(
                button: button,
                direction: direction,
                speed: speedClass,
                scrollDirection: scrollDirection,
                scrollClass: .continuous
            )
        }
    }
}

/// Pure reducer for D5a Free Mode held-direction state.
public struct FreeModeEngine: Sendable {
    private var isActive = false
    private var heldDirections: Set<FreeModeDirection> = []
    private var heldScrollDirections: Set<FreeModeScrollDirection> = []
    private var pendingButton: FreeModeButton?
    private var pendingButtonHasResolvedMovement = false
    private var heldSpeedModifiers: Set<FreeModeSpeedModifier> = []

    public init() {}

    @discardableResult
    public mutating func enter() -> FreeModeSnapshot {
        isActive = true
        heldDirections.removeAll(keepingCapacity: true)
        heldScrollDirections.removeAll(keepingCapacity: true)
        pendingButton = nil
        pendingButtonHasResolvedMovement = false
        heldSpeedModifiers.removeAll(keepingCapacity: true)
        return snapshot
    }

    @discardableResult
    public mutating func exit() -> FreeModeSnapshot {
        isActive = false
        heldDirections.removeAll(keepingCapacity: true)
        heldScrollDirections.removeAll(keepingCapacity: true)
        pendingButton = nil
        pendingButtonHasResolvedMovement = false
        heldSpeedModifiers.removeAll(keepingCapacity: true)
        return snapshot
    }

    @discardableResult
    public mutating func hold(_ direction: FreeModeDirection) -> FreeModeSnapshot {
        guard isActive else { return snapshot }
        heldDirections.insert(direction)
        recordPendingButtonMovementIfNeeded()
        return snapshot
    }

    @discardableResult
    public mutating func release(
        _ direction: FreeModeDirection
    ) -> FreeModeSnapshot {
        heldDirections.remove(direction)
        recordPendingButtonMovementIfNeeded()
        return snapshot
    }

    @discardableResult
    public mutating func holdScroll(
        _ direction: FreeModeScrollDirection
    ) -> FreeModeSnapshot {
        guard isActive else { return snapshot }
        heldScrollDirections.insert(direction)
        return snapshot
    }

    @discardableResult
    public mutating func releaseScroll(
        _ direction: FreeModeScrollDirection
    ) -> FreeModeSnapshot {
        heldScrollDirections.remove(direction)
        return snapshot
    }

    @discardableResult
    public mutating func pressButton(_ button: FreeModeButton) -> FreeModeSnapshot {
        guard isActive, pendingButton == nil else { return snapshot }
        pendingButton = button
        pendingButtonHasResolvedMovement = resolvedDirection != nil
        return snapshot
    }

    @discardableResult
    public mutating func releaseButton(_ button: FreeModeButton) -> FreeModeSnapshot {
        releaseButtonWithGestureIntent(button).snapshot
    }

    /// Completes a matching pending button as an execution-free gesture intent.
    /// The returned intent contains no position, timing, history, or output.
    public mutating func releaseButtonWithGestureIntent(
        _ button: FreeModeButton
    ) -> (snapshot: FreeModeSnapshot, gestureIntent: FreeModeButtonGestureIntent?) {
        guard pendingButton == button else {
            return (snapshot, nil)
        }
        let gestureIntent: FreeModeButtonGestureIntent =
            pendingButtonHasResolvedMovement ? .drag(button) : .click(button)
        pendingButton = nil
        pendingButtonHasResolvedMovement = false
        return (snapshot, gestureIntent)
    }

    @discardableResult
    public mutating func holdSpeed(_ speed: FreeModeSpeedModifier) -> FreeModeSnapshot {
        guard isActive else { return snapshot }
        heldSpeedModifiers.insert(speed)
        return snapshot
    }

    @discardableResult
    public mutating func releaseSpeed(_ speed: FreeModeSpeedModifier) -> FreeModeSnapshot {
        heldSpeedModifiers.remove(speed)
        return snapshot
    }

    public var snapshot: FreeModeSnapshot {
        FreeModeSnapshot(
            isActive: isActive,
            heldDirections: heldDirections,
            direction: isActive ? resolvedDirection : nil,
            heldScrollDirections: heldScrollDirections,
            scrollDirection: isActive ? resolvedScrollDirection : nil,
            pendingButton: isActive ? pendingButton : nil,
            heldSpeedModifiers: heldSpeedModifiers,
            speedClass: isActive ? resolvedSpeedClass : .base
        )
    }

    private var resolvedDirection: FreeModeVector? {
        let vertical: Int = (heldDirections.contains(.up) ? 1 : 0)
            - (heldDirections.contains(.down) ? 1 : 0)
        let horizontal: Int = (heldDirections.contains(.right) ? 1 : 0)
            - (heldDirections.contains(.left) ? 1 : 0)
        return switch (vertical, horizontal) {
        case (1, 0): .up
        case (-1, 0): .down
        case (0, -1): .left
        case (0, 1): .right
        case (1, -1): .upLeft
        case (1, 1): .upRight
        case (-1, -1): .downLeft
        case (-1, 1): .downRight
        default: nil
        }
    }

    private var resolvedScrollDirection: FreeModeScrollVector? {
        let vertical: Int = (heldScrollDirections.contains(.up) ? 1 : 0)
            - (heldScrollDirections.contains(.down) ? 1 : 0)
        let horizontal: Int = (heldScrollDirections.contains(.right) ? 1 : 0)
            - (heldScrollDirections.contains(.left) ? 1 : 0)
        return switch (vertical, horizontal) {
        case (1, 0): .up
        case (-1, 0): .down
        case (0, -1): .left
        case (0, 1): .right
        case (1, -1): .upLeft
        case (1, 1): .upRight
        case (-1, -1): .downLeft
        case (-1, 1): .downRight
        default: nil
        }
    }

    private var resolvedSpeedClass: FreeModeSpeedClass {
        if heldSpeedModifiers.contains(.fast8) { return .fast8 }
        if heldSpeedModifiers.contains(.fast4) { return .fast4 }
        if heldSpeedModifiers.contains(.fast2) { return .fast2 }
        return heldSpeedModifiers.contains(.slow) ? .slow : .base
    }

    private mutating func recordPendingButtonMovementIfNeeded() {
        guard pendingButton != nil, resolvedDirection != nil else { return }
        pendingButtonHasResolvedMovement = true
    }
}
