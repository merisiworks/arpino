/// How many keys have chosen something so far. A row, then a cell, then one of its 16 points.
public enum GridSelectionStage: Int, Equatable, Sendable {
    case fullGrid = 0
    case rowSelected = 1
    case cellSelected = 2
    case resolved = 3
}

/// What the grid keys have chosen.
enum GridSelectionState: Equatable, Sendable {
    case fullGrid
    case row(Int)
    case cell(row: Int, column: Int)
    /// A point of a cell. Its number goes from 0 to 15, line by line.
    case resolved(row: Int, column: Int, subgridIndex: Int)

    var stage: GridSelectionStage {
        switch self {
        case .fullGrid: .fullGrid
        case .row: .rowSelected
        case .cell: .cellSelected
        case .resolved: .resolved
        }
    }

    func advanced(with keyIndex: Int) -> GridSelectionState {
        switch self {
        case .fullGrid: .row(keyIndex)
        case .row(let row): .cell(row: row, column: keyIndex)
        case .cell(let row, let column): .resolved(row: row, column: column, subgridIndex: keyIndex)
        case .resolved: self
        }
    }

    func undoing() -> GridSelectionState {
        switch self {
        case .fullGrid, .row: .fullGrid
        case .cell(let row, _): .row(row)
        case .resolved(let row, let column, _): .cell(row: row, column: column)
        }
    }
}

/// The number of columns and rows. The grid of a window has fewer of them than the grid of a display, and that of a
/// very small window can have just one. So the cells never get too small for their letters. There are never more than
/// 16, because there are 16 keys to choose with.
public struct GridResolution: Equatable, Sendable {
    public static let display = GridResolution(columns: 16, rows: 16)

    public let columns: Int
    public let rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = min(16, max(1, columns))
        self.rows = min(16, max(1, rows))
    }

    /// The cells of a window are about as large as those of its display.
    public init(for geometry: OverlayGeometry) {
        let part = geometry.partOfDisplay
        self.init(columns: Int((part.width * 16).rounded()), rows: Int((part.height * 16).rounded()))
    }

    func accepts(_ keyIndex: Int, for state: GridSelectionState) -> Bool {
        switch state {
        case .fullGrid: keyIndex < rows
        case .row: keyIndex < columns
        case .cell: keyIndex < 16
        case .resolved: false
        }
    }

    /// The part of the grid that is chosen.
    func field(_ state: GridSelectionState) -> GridField {
        switch state {
        case .fullGrid:
            GridField(column: 0, of: 1, row: 0, of: 1)
        case .row(let row):
            GridField(column: 0, of: 1, row: row, of: rows)
        case .cell(let row, let column):
            GridField(column: column, of: columns, row: row, of: rows)
        case .resolved(let row, let column, let index):
            GridField(column: column * 4 + index % 4, of: columns * 4, row: row * 4 + index / 4, of: rows * 4)
        }
    }
}

/// One field of a grid whose fields all have the same size.
struct GridField: Equatable {
    let region: NormalizedGridRect
    let center: NormalizedGridPoint

    init(column: Int, of columns: Int, row: Int, of rows: Int) {
        region = NormalizedGridRect(
            x: Double(column) / Double(columns), y: Double(row) / Double(rows),
            width: 1 / Double(columns), height: 1 / Double(rows))
        center = NormalizedGridPoint(
            x: (Double(column) + 0.5) / Double(columns), y: (Double(row) + 0.5) / Double(rows))
    }
}
