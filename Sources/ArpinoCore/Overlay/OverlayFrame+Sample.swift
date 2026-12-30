extension OverlayFrame {
    /// The sample in Settings → Appearance: 16 cells fill the whole drawing, and one of them is chosen.
    public static func sample(theme: VisualTheme, settings: RuntimeSettings) -> OverlayFrame {
        let display = DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 640, height: 400))
        var grid = GridEngine(keyMatrix: settings.gridKeys)
        for key in settings.gridKeys.keys.prefix(3) { _ = grid.handle(.selectionKey(key)) }
        var frame = OverlayFrame(
            presentationGeneration: 1, theme: theme, geometry: OverlayGeometry(display: display), grid: grid.snapshot)
        frame.clicksAreOn = true
        frame.clickKeyName = settings.actionKeys.name(of: .click)
        frame.showsWholeGrid = true
        frame.layout.fieldColumns = 4
        frame.layout.fieldRows = 4
        frame.layout.labelRegion = .full
        // The third key of the first row was the last one.
        let chosen = NormalizedGridRect(x: 0.5, y: 0, width: 0.25, height: 0.25)
        frame.selectedRegion = chosen
        frame.subgridRegion = nil
        // The letter is in the middle of the cell. The mark is beside it, so that both can be seen.
        frame.reticle = NormalizedGridPoint(x: chosen.x + chosen.width * 0.85, y: chosen.y + chosen.height * 0.85)
        return frame
    }
}
