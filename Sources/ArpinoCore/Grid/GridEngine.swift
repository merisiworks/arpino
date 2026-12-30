import Foundation

/// One key of the open grid that chooses, or changes what the next click does.
public enum GridEvent: Equatable, Sendable {
    case selectionKey(String)
    case undo
    case cycleAction
    case cycleButton
    case cycleClickCount
    case toggleContinuousGrid
}

/// What one event did to the grid.
public struct GridDecision: Equatable, Sendable {
    /// The grid after the event.
    public let snapshot: GridSnapshot
    /// False if the event means nothing at this moment. Then the grid is as it was.
    public let accepted: Bool
}

/// The grid as the overlay shows it.
public struct GridSnapshot: Equatable, Sendable {
    public let stage: GridSelectionStage
    /// What is chosen. Nil at the whole grid.
    public let selectedRegion: NormalizedGridRect?
    /// The part of the grid that is divided further, or that was divided last.
    public let subgridRegion: NormalizedGridRect?
    /// Where a click key clicks. Nil as long as nothing is chosen.
    public let reticle: NormalizedGridPoint?
    public let nudge: NudgePresentation?
    /// Continuous Grid: a click opens the next grid.
    public let isContinuous: Bool
    /// What the confirm key does.
    let pointerSelection: PointerSelection
    let gridResolution: GridResolution
    /// The keys that the grid accepts. Its labels show the same ones.
    public let keyMatrix: GridKeyMatrix
}

/// The grid without a display: which spot the keys have chosen, and what the confirm key does there. It knows no clock
/// and it never clicks. The runtime gives it one event after the other and shows what comes back.
public struct GridEngine: Sendable {
    public let keyMatrix: GridKeyMatrix
    private let resolution: GridResolution

    private var state = GridSelectionState.fullGrid
    /// Where the arrow keys have moved the spot. The next grid key still chooses in the same part of the grid.
    private var nudge: Nudge?
    /// A click key has taken the middle of an unfinished choice, so no further grid key counts.
    private(set) var isTaken = false

    /// What the confirm key and the last grid key do.
    private(set) var pointerSelection: PointerSelection
    private(set) var isContinuous = false

    private struct Nudge {
        let id = UUID()
        var spot: NormalizedGridPoint
        /// Where the nudge has begun on the desktop, and where the spot is now. Nil before the first step.
        var way: (start: DesktopPoint, end: DesktopPoint)?

        var presentation: NudgePresentation {
            guard let (start, end) = way else { return NudgePresentation(entryID: id, right: 0, down: 0) }
            return NudgePresentation(entryID: id, right: end.x - start.x, down: end.y - start.y)
        }
    }

    public init(
        pointerSelection: PointerSelection = .default, gridResolution: GridResolution = .display,
        keyMatrix: GridKeyMatrix
    ) {
        self.pointerSelection = pointerSelection
        resolution = gridResolution
        self.keyMatrix = keyMatrix
    }

    // MARK: The state

    /// Whether the spot is final. After that, a grid key counts only in Continuous Grid, and there it begins the next
    /// spot.
    var isFinal: Bool { isTaken || state.stage == .resolved }
    /// Whether the keys have chosen anything.
    var hasChoice: Bool { isTaken || nudge != nil || state != .fullGrid }
    /// Where a click key clicks: the spot of the arrow keys, or the middle of what is chosen so far.
    var clickSpot: NormalizedGridPoint { nudge?.spot ?? resolution.field(state).center }

    public var snapshot: GridSnapshot {
        let field = resolution.field(state), stage = isFinal ? .resolved : state.stage
        let subgrid: NormalizedGridRect? = switch stage {
        case .fullGrid, .rowSelected: nil
        case .cellSelected: field.region
        case .resolved: state.stage == .resolved ? resolution.field(state.undoing()).region : field.region
        }
        return GridSnapshot(
            stage: stage,
            selectedRegion: stage == .fullGrid ? nil : field.region,
            subgridRegion: subgrid,
            reticle: hasChoice ? clickSpot : nil,
            nudge: nudge?.presentation,
            isContinuous: isContinuous, pointerSelection: pointerSelection, gridResolution: resolution,
            keyMatrix: keyMatrix)
    }

    // MARK: Events

    public mutating func handle(_ event: GridEvent) -> GridDecision {
        let isAccepted = switch event {
        case .selectionKey(let key): choose(key)
        case .undo: undo()
        case .cycleAction, .cycleButton, .cycleClickCount: changeAction(event)
        case .toggleContinuousGrid: toggleContinuousGrid()
        }
        return GridDecision(snapshot: snapshot, accepted: isAccepted)
    }

    private mutating func choose(_ key: String) -> Bool {
        guard !isFinal || isContinuous else { return false }
        let start = isFinal ? .fullGrid : state
        guard let index = keyMatrix.index(of: key), resolution.accepts(index, for: start) else { return false }
        state = start.advanced(with: index)
        nudge = nil
        isTaken = false
        return true
    }

    /// Takes back what the arrow keys and a click key have done, and otherwise the last grid key.
    private mutating func undo() -> Bool {
        guard hasChoice else { return false }
        if isTaken || nudge != nil {
            isTaken = false
            nudge = nil
        } else {
            state = state.undoing()
        }
        return true
    }

    private mutating func changeAction(_ event: GridEvent) -> Bool {
        guard let selection = pointerSelection.changed(by: event) else { return false }
        pointerSelection = selection
        return true
    }

    private mutating func toggleContinuousGrid() -> Bool {
        guard !isFinal || isContinuous else { return false }
        isContinuous.toggle()
        startOver()
        return true
    }

    /// A click key clicks where the keys have come so far. So the spot is final now.
    mutating func take() { isTaken = true }

    /// The press that has made the spot final means nothing any more. So the next grid key counts again.
    mutating func reopen() {
        if isTaken {
            isTaken = false
        } else if state.stage == .resolved {
            state = state.undoing()
            nudge = nil
        }
    }

    // MARK: Nudge

    /// Shows that the spot can move now, before anything moves it.
    @discardableResult
    mutating func beginNudge() -> GridDecision {
        guard nudge == nil else { return GridDecision(snapshot: snapshot, accepted: false) }
        nudge = Nudge(spot: clickSpot)
        return GridDecision(snapshot: snapshot, accepted: true)
    }

    /// Moves the spot by some points, but not over the edge of the grid. It begins at the given place, or where the
    /// step before has ended, or where a click would land now. The steps count on the desktop, in whole points, so each
    /// step moves the click by exactly its length.
    @discardableResult
    mutating func nudge(
        _ direction: Direction, by points: Double, from place: DesktopPoint? = nil, in geometry: OverlayGeometry
    ) -> GridDecision {
        // The steps before belong to another place.
        if place != nil { self.nudge = nil }
        let isNew = beginNudge().accepted
        guard var nudge else { return GridDecision(snapshot: snapshot, accepted: false) }
        let start = nudge.way?.end ?? place ?? geometry.desktopPoint(at: nudge.spot)
        let end = geometry.targetFrame.point(direction, of: start, by: points)
        nudge.way = (nudge.way?.start ?? start, end)
        nudge.spot = geometry.gridPoint(at: end) ?? nudge.spot
        self.nudge = nudge
        return GridDecision(snapshot: snapshot, accepted: isNew || end != start)
    }

    // MARK: Starting over

    /// Goes back to the whole grid for the next spot. The action and Continuous Grid stay as they are.
    mutating func startOver() {
        state = .fullGrid
        nudge = nil
        isTaken = false
    }

    /// What is chosen stays as it is.
    mutating func endContinuousGrid() { isContinuous = false }
}
