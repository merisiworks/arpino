@testable import ArpinoCore

extension OverlayFrame {
    /// A frame over a window, with nothing in it but the given parts. The window covers this part of the display.
    static func inWindow(
        _ part: NormalizedGridRect = .full, stage: GridSelectionStage = .fullGrid, cells: [GridCell] = [],
        cellsPerSide: Int = 16, theme: VisualTheme
    ) throws -> OverlayFrame {
        var frame = try OverlayFrame.grid(theme: theme).inWindow(part)
        frame.stage = stage
        frame.layout.fieldColumns = cellsPerSide
        frame.layout.fieldRows = cellsPerSide
        frame.layout.labelColumns = cellsPerSide
        frame.layout.labelRows = cellsPerSide
        frame.layout.cells = cells
        return frame
    }

    /// The same grid over a window that covers this part of the display.
    func inWindow(_ part: NormalizedGridRect = .full) throws -> OverlayFrame {
        let display = geometry.display, screen = display.frame
        let window = DesktopRect(
            x: screen.x + part.x * screen.width, y: screen.y + part.y * screen.height,
            width: part.width * screen.width, height: part.height * screen.height)
        return with(\.geometry, try OverlayGeometry(
            window: 900, frame: window,
            on: DisplaySnapshot(generation: 1, displays: [display])))
    }
}
