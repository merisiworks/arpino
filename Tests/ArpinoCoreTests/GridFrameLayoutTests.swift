@testable import ArpinoCore
import Testing

private let keys = ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "Q", "W", "E", "R", "T", "Y"]

private func layout(after letters: String) -> GridFrameLayout {
    GridFrameLayout(GridEngine.after(letters).snapshot)
}

@Test("Each of the 256 cells shows the letters of its row and its column")
func layoutOfTheWholeGrid() {
    let layout = layout(after: "")
    #expect(layout.labelRegion == .full)
    #expect(layout.labelColumns == 16 && layout.labelRows == 16)
    #expect(layout.cells.map(\.label) == keys.flatMap { row in keys.map { row + $0 } })
    #expect(layout.cells.enumerated().allSatisfy { index, cell in cell.column == index % 16 && cell.row == index / 16 })
}

@Test("In a chosen row, each cell shows the letter of its column")
func layoutOfARow() {
    let layout = layout(after: "G")
    #expect(layout.labelRegion == NormalizedGridRect(x: 0, y: 4.0 / 16, width: 1, height: 1.0 / 16))
    #expect(layout.labelColumns == 16 && layout.labelRows == 1)
    #expect(layout.cells.map(\.label) == keys)
    #expect(layout.cells.last == GridCell(label: "Y", column: 15, row: 0))
}

@Test("A chosen cell shows its 16 points, also after one of them is chosen", arguments: ["GH", "GHJ"])
func layoutOfACell(letters: String) {
    let layout = layout(after: letters)
    #expect(layout.labelRegion == NormalizedGridRect(x: 5.0 / 16, y: 4.0 / 16, width: 1.0 / 16, height: 1.0 / 16))
    #expect(layout.labelColumns == 4 && layout.labelRows == 4)
    #expect(layout.cells.map(\.label) == keys)
    #expect(layout.cells.last == GridCell(label: "Y", column: 3, row: 3))
}

@Test("The confirm key shows the 16 points of the place that it acts on")
func layoutAfterTheConfirmKey() {
    func layout(after letters: String) -> GridFrameLayout {
        var grid = GridEngine.after(letters)
        grid.take()
        return GridFrameLayout(grid.snapshot)
    }
    #expect(layout(after: "").labelRegion == .full)
    #expect(layout(after: "G").labelRegion == NormalizedGridRect(x: 0, y: 4.0 / 16, width: 1, height: 1.0 / 16))
    #expect(layout(after: "G").labelColumns == 4 && layout(after: "G").labelRows == 4)
}

@Test("The grid of a window shows only the keys that it accepts")
func layoutOfAWindowGrid() {
    var grid = GridEngine(gridResolution: GridResolution(columns: 4, rows: 5))
    let whole = GridFrameLayout(grid.snapshot)
    #expect(whole.fieldColumns == 4 && whole.fieldRows == 5 && whole.labelColumns == 4 && whole.labelRows == 5)
    #expect(whole.cells.map(\.label) == [
        "AA", "AS", "AD", "AF",
        "SA", "SS", "SD", "SF",
        "DA", "DS", "DD", "DF",
        "FA", "FS", "FD", "FF",
        "GA", "GS", "GD", "GF",
    ])
    grid.choose("G")
    let row = GridFrameLayout(grid.snapshot)
    #expect(row.fieldColumns == 4 && row.fieldRows == 5 && row.labelColumns == 4 && row.labelRows == 1)
    #expect(row.cells.map(\.label) == ["A", "S", "D", "F"])
}
