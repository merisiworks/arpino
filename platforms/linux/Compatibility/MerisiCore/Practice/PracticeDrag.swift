import Foundation

/// Where the pretend parcel is in its local pickup/carry/drop cycle.
public enum PracticeDragPhase: Equatable, Sendable {
    /// Resting at its pickup spot; the selection is elsewhere.
    case resting
    /// A completed grid selection rests on the parcel. Pickup still needs a
    /// separate, fresh drag-key edge.
    case sourceSelected
    /// Picked up. Completed grid selections move it; none drops it.
    case carrying
    /// Put down by a separate drop edge, awaiting its visible settlement.
    case dropped
}

/// A Practice-only parcel. It has no relationship to the system pointer,
/// a mouse button, or any native drag owner.
public struct PracticeDragFrame: Equatable, Sendable {
    public let goal: PracticeDragGoal
    public let parcel: NormalizedGridPoint
    public let phase: PracticeDragPhase
    public let gesture: DragControl.Gesture
    /// True once a carried parcel has visibly left its pickup spot.
    public let hasTravelled: Bool

    public var isOverDestination: Bool {
        parcel.x >= goal.destination.x &&
            parcel.x <= goal.destination.x + goal.destination.width &&
            parcel.y >= goal.destination.y &&
            parcel.y <= goal.destination.y + goal.destination.height
    }
}

/// The outcome of one accepted lesson edge.
public enum PracticeDragStep: Equatable, Sendable {
    /// No state changed; the edge was not this parcel's to use.
    case ignored
    /// The drag key was pressed before the parcel was selected.
    case needsSourceSelection
    /// A completed selection missed the resting parcel.
    case sourceMissed
    case sourceSelected
    /// The press is recorded; pickup or drop waits for its own release.
    case pending
    case pickedUp
    case moved
    /// Put down where it was picked up: nothing to score.
    case droppedWithoutTravel
    case dropped(NormalizedGridPoint)
}

/// Mirrors the dedicated drag grammar of the real runtime for one local
/// parcel: select the source, pick it up with a fresh configured drag-key
/// edge, move it with completed grid selections, then drop it with a separate
/// edge. Toggle picks up and drops on each tap's release; Hold picks up on
/// the press and drops on that same press's release. Press identities are
/// the kernel's physical origins, so a stale, repeated or unpaired release
/// can never pick up or drop.
public struct PracticeDrag: Sendable {
    private enum Purpose: Equatable, Sendable { case pickup, drop }

    private let goal: PracticeDragGoal
    private let gesture: DragControl.Gesture
    private var phase: PracticeDragPhase = .resting
    private var parcel: NormalizedGridPoint
    private var pickupPoint: NormalizedGridPoint?
    /// Toggle: the one press awaiting its release. Hold: the held origin.
    private var origin: (id: UUID, purpose: Purpose)?

    public init?(goal: PracticeDragGoal, gesture: DragControl.Gesture) {
        guard goal.isValid else { return nil }
        self.goal = goal
        self.gesture = gesture
        parcel = goal.sourceCentre
    }

    public var frame: PracticeDragFrame {
        PracticeDragFrame(goal: goal, parcel: parcel, phase: phase,
                          gesture: gesture, hasTravelled: hasTravelled)
    }

    public var isCarrying: Bool { phase == .carrying }

    /// A drag-key press this parcel owns has not been released yet.
    public var hasLiveOrigin: Bool { origin != nil }

    /// Toggle defers its pickup or drop to the release; navigation in the
    /// meantime is ignored exactly as the real runtime ignores it.
    public var blocksNavigation: Bool { gesture == .toggle && origin != nil }

    public func ownsRelease(_ id: UUID) -> Bool { origin?.id == id }

    public var droppedPoint: NormalizedGridPoint? {
        phase == .dropped ? parcel : nil
    }

    private var hasTravelled: Bool {
        guard let pickupPoint else { return false }
        return parcel != pickupPoint
    }

    /// A completed three-key selection. It selects the resting parcel or
    /// moves the carried one; it never picks up or drops.
    public mutating func select(_ point: NormalizedGridPoint) -> PracticeDragStep {
        guard point.x.isFinite, point.y.isFinite,
              (0...1).contains(point.x), (0...1).contains(point.y),
              !blocksNavigation else { return .ignored }
        switch phase {
        case .resting, .sourceSelected:
            let inside = point.x >= goal.source.x &&
                point.x <= goal.source.x + goal.source.width &&
                point.y >= goal.source.y &&
                point.y <= goal.source.y + goal.source.height
            phase = inside ? .sourceSelected : .resting
            return inside ? .sourceSelected : .sourceMissed
        case .carrying:
            parcel = point
            return .moved
        case .dropped:
            return .ignored
        }
    }

    /// A new grid selection began, so any earlier source selection is gone.
    public mutating func selectionStarted() {
        if phase == .sourceSelected, origin == nil { phase = .resting }
    }

    public mutating func press(_ id: UUID) -> PracticeDragStep {
        guard origin == nil else { return .ignored }
        switch (phase, gesture) {
        case (.resting, _):
            return .needsSourceSelection
        case (.sourceSelected, .toggle):
            origin = (id, .pickup)
            return .pending
        case (.sourceSelected, .hold):
            origin = (id, .drop)
            pickUp()
            return .pickedUp
        case (.carrying, .toggle):
            origin = (id, .drop)
            return .pending
        case (.carrying, .hold), (.dropped, _):
            // A carried Hold parcel always has its live origin.
            return .ignored
        }
    }

    public mutating func release(_ id: UUID) -> PracticeDragStep {
        guard let origin, origin.id == id else { return .ignored }
        self.origin = nil
        switch origin.purpose {
        case .pickup:
            guard phase == .sourceSelected else { return .ignored }
            pickUp()
            return .pickedUp
        case .drop:
            guard phase == .carrying else { return .ignored }
            guard hasTravelled else {
                phase = .resting
                parcel = goal.sourceCentre
                pickupPoint = nil
                return .droppedWithoutTravel
            }
            phase = .dropped
            return .dropped(parcel)
        }
    }

    private mutating func pickUp() {
        phase = .carrying
        pickupPoint = parcel
    }
}
