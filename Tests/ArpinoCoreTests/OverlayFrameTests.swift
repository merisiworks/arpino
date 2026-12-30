@testable import ArpinoCore
import Testing

private let left = DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_000, height: 800))
private let middle = DisplayDescriptor(id: 2, frame: DesktopRect(x: 1_000, y: 0, width: 1_000, height: 800))
private let right = DisplayDescriptor(id: 3, frame: DesktopRect(x: 2_000, y: 0, width: 1_000, height: 800))

private func frame(
    _ letters: String = "", on display: DisplayDescriptor = left, of displays: [DisplayDescriptor] = [left],
    clicks: Bool = true, freeMode: OverlayFreeMode? = nil
) -> OverlayFrame {
    OverlayFrame(
        presentationGeneration: 1,
        environment: RuntimeEnvironment(
            configurationGeneration: 1,
            displaySnapshot: DisplaySnapshot(generation: 1, displays: displays),
            capability: Capability(generation: 1, hasPermission: true, clicksAreOn: clicks)),
        geometry: OverlayGeometry(display: display),
        grid: GridEngine.after(letters).snapshot, freeMode: freeMode)
}

@Test("A frame shows what the grid keys have chosen so far", arguments: ["", "G", "GH", "GHJ"])
func frameOfTheGrid(letters: String) {
    let grid = GridEngine.after(letters).snapshot, frame = frame(letters)
    #expect(frame.content == .grid(grid.stage))
    #expect(frame.layout == GridFrameLayout(grid))
    #expect(frame.selectedRegion == grid.selectedRegion)
    #expect(frame.subgridRegion == grid.subgridRegion)
    #expect(frame.reticle == grid.reticle.map(frame.geometry.mark))
}

@Test("In Free Mode there are no letters and there is no chosen spot, because the pointer itself moves")
func frameOfFreeMode() {
    let frame = frame("GHJ", freeMode: OverlayFreeMode(FreeModeHeldKeys()))
    #expect(frame.content == .freeMode)
    #expect(frame.layout.cells.isEmpty)
    #expect(frame.layout.fieldColumns == 16 && frame.layout.fieldRows == 16)
    #expect(frame.reticle == nil)
}

@Test("Each choice leaves less of the grid, and a target, a nudge, Free Mode and Quick Mode need none of it")
func visiblePartOfTheGrid() throws {
    #expect(frame().visiblePart == .full)
    #expect(frame("G").visiblePart == NormalizedGridRect(x: 0, y: 4 / 16, width: 1, height: 1 / 16))
    #expect(frame("GH").visiblePart == NormalizedGridRect(x: 5 / 16, y: 4 / 16, width: 1 / 16, height: 1 / 16))
    #expect(frame("GHJ").visiblePart == nil)

    var engine = GridEngine.after("GHJ")
    _ = engine.beginNudge()
    #expect(OverlayFrame(
        presentationGeneration: 1, theme: .defaults, geometry: OverlayGeometry(display: left), grid: engine.snapshot
    ).visiblePart == nil)
    #expect(frame(freeMode: OverlayFreeMode(FreeModeHeldKeys())).visiblePart == nil)
    #expect(frame().with(\.quickMode, .init(statusFragments: [], hints: [])).visiblePart == nil)
}

@Test("The sample in the settings shows the whole grid with one point chosen")
func visiblePartOfTheSample() {
    let sample = OverlayFrame.sample(theme: .defaults, settings: .defaults)
    #expect(sample.visiblePart == .full && sample.selectedRegion != nil && sample.reticle != nil)
}

@Test("The sample shows what the setting for hints does", arguments: [true, false])
func hintsOfTheSample(hints: Bool) throws {
    let theme = try VisualTheme.with(["appearance.hints": .boolean(hints)])
    let sample = OverlayFrame.sample(theme: theme, settings: .defaults)
    #expect(sample.visibleStatusText == (hints ? "Target selected · Space to click" : "Target selected"))
    let withOtherKey = OverlayFrame.sample(theme: theme, settings: try .testing(["actions.click": "O"]))
    #expect(withOtherKey.visibleStatusText == (hints ? "Target selected · O to click" : "Target selected"))
}

@Test("A frame says which display it is on, but only if there are several")
func positionOfTheDisplay() {
    let all = [right, left, middle]
    #expect(frame(on: left, of: all).displayPosition == "Display 1 of 3")
    #expect(frame(on: right, of: all).displayPosition == "Display 3 of 3")
    #expect(frame(on: left, of: [left]).displayPosition == nil)
}

@Test("A frame knows whether clicks are on")
func clicksInAFrame() {
    #expect(frame().clicksAreOn)
    #expect(!frame(clicks: false).clicksAreOn)
}
