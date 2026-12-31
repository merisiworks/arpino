import Foundation

/// The finite set of visible choices at the first two stages of a grid
/// selection. Full-display grids retain the established 16-by-16 grammar;
/// active-window grids can use fewer, proportionally spaced choices.
public struct GridResolution: Equatable, Sendable {
    public static let display = GridResolution(columns: 16, rows: 16)

    public let columns: Int
    public let rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = min(16, max(4, columns))
        self.rows = min(16, max(4, rows))
    }

    public static func activeWindow(
        targetFrame: DesktopRect,
        on display: DisplayDescriptor
    ) -> Self {
        guard
            targetFrame.isFiniteAndPositive,
            display.frame.isFiniteAndPositive
        else {
            return .display
        }
        return Self(
            columns: Int((targetFrame.width / display.frame.width * 16).rounded()),
            rows: Int((targetFrame.height / display.frame.height * 16).rounded())
        )
    }

    func accepts(
        _ keyIndex: Int,
        for state: GridSelectionState
    ) -> Bool {
        switch state {
        case .fullGrid:
            keyIndex < rows
        case .row:
            keyIndex < columns
        case .cell:
            keyIndex < 16
        case .resolved:
            false
        }
    }
}

/// Immutable, non-effect grid-selection presentation state.
public struct GridSelectionSnapshot: Equatable, Sendable {
    public let stage: GridSelectionStage
    public let selectedRegion: NormalizedGridRect?
    public let subgridRegion: NormalizedGridRect?
    public let reticle: NormalizedGridPoint?
    /// The visible first- and second-stage choice counts used to produce this
    /// snapshot. Keeping it in the presentation value prevents a reducer from
    /// being rendered with a different grid than the one that accepted keys.
    public let gridResolution: GridResolution
    /// The one validated matrix that accepted the keys for this snapshot, so
    /// its labels can never come from a different key layout.
    public let keyMatrix: GridKeyMatrix

    public var selectionDepth: Int { stage.rawValue }

    public static let fullGrid = GridSelectionSnapshot(
        stage: .fullGrid,
        selectedRegion: nil,
        subgridRegion: nil,
        reticle: nil,
        gridResolution: .display,
        keyMatrix: .macOSDefault
    )

    init(
        state: GridSelectionState,
        resolution: GridResolution = .display,
        keyMatrix: GridKeyMatrix = .macOSDefault
    ) {
        switch state {
        case .fullGrid:
            self = GridSelectionSnapshot(
                stage: .fullGrid,
                selectedRegion: nil,
                subgridRegion: nil,
                reticle: nil,
                gridResolution: resolution,
                keyMatrix: keyMatrix
            )
        case .row(let row):
            self = GridSelectionSnapshot(
                stage: .rowSelected,
                selectedRegion: NormalizedGridRect(
                    x: 0,
                    y: Double(row) / Double(resolution.rows),
                    width: 1,
                    height: 1.0 / Double(resolution.rows)
                ),
                subgridRegion: nil,
                reticle: NormalizedGridPoint(
                    x: 0.5,
                    y: (Double(row) + 0.5) / Double(resolution.rows)
                ),
                gridResolution: resolution,
                keyMatrix: keyMatrix
            )
        case .cell(let row, let column):
            let cell = NormalizedGridRect(
                x: Double(column) / Double(resolution.columns),
                y: Double(row) / Double(resolution.rows),
                width: 1.0 / Double(resolution.columns),
                height: 1.0 / Double(resolution.rows)
            )
            self = GridSelectionSnapshot(
                stage: .cellSelected,
                selectedRegion: cell,
                subgridRegion: cell,
                reticle: NormalizedGridPoint(
                    x: (Double(column) + 0.5) / Double(resolution.columns),
                    y: (Double(row) + 0.5) / Double(resolution.rows)
                ),
                gridResolution: resolution,
                keyMatrix: keyMatrix
            )
        case .resolved(let row, let column, let subgridIndex):
            let subgridRow = subgridIndex / 4
            let subgridColumn = subgridIndex % 4
            let resolvedColumn = column * 4 + subgridColumn
            let resolvedRow = row * 4 + subgridRow
            let subgridRegion = NormalizedGridRect(
                x: Double(column) / Double(resolution.columns),
                y: Double(row) / Double(resolution.rows),
                width: 1.0 / Double(resolution.columns),
                height: 1.0 / Double(resolution.rows)
            )
            self = GridSelectionSnapshot(
                stage: .resolved,
                selectedRegion: NormalizedGridRect(
                    x: Double(resolvedColumn) / Double(resolution.columns * 4),
                    y: Double(resolvedRow) / Double(resolution.rows * 4),
                    width: 1.0 / Double(resolution.columns * 4),
                    height: 1.0 / Double(resolution.rows * 4)
                ),
                subgridRegion: subgridRegion,
                reticle: NormalizedGridPoint(
                    x: (Double(resolvedColumn) + 0.5) / Double(resolution.columns * 4),
                    y: (Double(resolvedRow) + 0.5) / Double(resolution.rows * 4)
                ),
                gridResolution: resolution,
                keyMatrix: keyMatrix
            )
        }
    }

    private init(
        stage: GridSelectionStage,
        selectedRegion: NormalizedGridRect?,
        subgridRegion: NormalizedGridRect?,
        reticle: NormalizedGridPoint?,
        gridResolution: GridResolution,
        keyMatrix: GridKeyMatrix
    ) {
        self.stage = stage
        self.selectedRegion = selectedRegion
        self.subgridRegion = subgridRegion
        self.reticle = reticle
        self.gridResolution = gridResolution
        self.keyMatrix = keyMatrix
    }
}

/// Stateful grid selection only. It exposes no behavior beyond selecting,
/// undoing, and resetting the immutable grid snapshot.
public struct GridSelectionReducer: Sendable {
    private var state: GridSelectionState = .fullGrid
    private let resolution: GridResolution
    public let keyMatrix: GridKeyMatrix

    public init(
        resolution: GridResolution = .display,
        keyMatrix: GridKeyMatrix = .macOSDefault
    ) {
        self.resolution = resolution
        self.keyMatrix = keyMatrix
    }

    public var snapshot: GridSelectionSnapshot {
        GridSelectionSnapshot(state: state, resolution: resolution, keyMatrix: keyMatrix)
    }

    @discardableResult
    public mutating func select(_ key: String) -> Bool {
        guard let keyIndex = keyMatrix.index(of: key) else {
            return false
        }
        guard resolution.accepts(keyIndex, for: state) else { return false }
        state = state.advanced(with: keyIndex)
        return true
    }

    @discardableResult
    public mutating func undo() -> Bool {
        guard state != .fullGrid else { return false }
        state = state.undoing()
        return true
    }

    public mutating func reset() {
        state = .fullGrid
    }
}

enum GridSelectionState: Equatable, Sendable {
    case fullGrid
    case row(Int)
    case cell(row: Int, column: Int)
    case resolved(row: Int, column: Int, subgridIndex: Int)

    func advanced(with keyIndex: Int) -> GridSelectionState {
        switch self {
        case .fullGrid:
            .row(keyIndex)
        case .row(let row):
            .cell(row: row, column: keyIndex)
        case .cell(let row, let column):
            .resolved(row: row, column: column, subgridIndex: keyIndex)
        case .resolved:
            self
        }
    }

    func undoing() -> GridSelectionState {
        switch self {
        case .fullGrid:
            self
        case .row:
            .fullGrid
        case .cell(let row, _):
            .row(row)
        case .resolved(let row, let column, _):
            .cell(row: row, column: column)
        }
    }
}
