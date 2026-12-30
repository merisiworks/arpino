public struct GridCell: Equatable, Sendable {
    public let label: String
    public let column: Int
    public let row: Int

    public init(label: String, column: Int, row: Int) {
        self.label = label
        self.column = column
        self.row = row
    }
}

/// The cells that have a label now, and where they are. The keys that come next choose one of them.
public struct GridFrameLayout: Equatable, Sendable {
    /// The number of columns and rows of the whole grid.
    public var fieldColumns: Int
    public var fieldRows: Int

    /// The cells with a label fill this part of the grid, in so many columns and rows.
    public var labelRegion = NormalizedGridRect.full
    public var labelColumns: Int
    public var labelRows: Int
    public var cells: [GridCell]

    private init(
        _ resolution: GridResolution, columns: Int, rows: Int, in region: NormalizedGridRect? = nil, labels: [String]
    ) {
        fieldColumns = resolution.columns
        fieldRows = resolution.rows
        labelRegion = region ?? .full
        labelColumns = columns
        labelRows = rows
        cells = labels.enumerated().map { index, label in
            GridCell(label: label, column: index % columns, row: index / columns)
        }
    }

    /// The labels are the keys that the grid accepts now.
    public init(_ grid: GridSnapshot) {
        let resolution = grid.gridResolution, keys = grid.keyMatrix.labels
        let columns = keys.prefix(resolution.columns), rows = keys.prefix(resolution.rows)
        switch grid.stage {
        case .fullGrid:
            self.init(
                resolution, columns: columns.count, rows: rows.count,
                labels: rows.flatMap { row in columns.map { row + $0 } })
        case .rowSelected:
            self.init(resolution, columns: columns.count, rows: 1, in: grid.selectedRegion, labels: Array(columns))
        case .cellSelected, .resolved:
            self.init(resolution, columns: 4, rows: 4, in: grid.subgridRegion, labels: keys)
        }
    }

    /// For Free Mode and Quick Mode, which draw no cells.
    static func withoutCells(_ resolution: GridResolution) -> Self {
        Self(resolution, columns: resolution.columns, rows: resolution.rows, labels: [])
    }
}
