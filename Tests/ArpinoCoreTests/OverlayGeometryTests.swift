@testable import ArpinoCore
import Testing

private let left = DisplayDescriptor(id: 1, frame: DesktopRect(x: -500, y: 100, width: 1_000, height: 800))
private let right = DisplayDescriptor(
    id: 2, frame: DesktopRect(x: 500, y: 300, width: 1_000, height: 800), scaleFactor: 2)
/// There is a gap of 200 points before this one.
private let far = DisplayDescriptor(id: 3, frame: DesktopRect(x: 1_700, y: 0, width: 1_000, height: 800))
private let displays = DisplaySnapshot(generation: 1, displays: [far, right, left])

private func window(
    x: Double, y: Double, width: Double, height: Double
) throws(RuntimeWindowFailure) -> OverlayGeometry {
    try OverlayGeometry(window: 7, frame: DesktopRect(x: x, y: y, width: width, height: height), on: displays)
}

// MARK: The place

@Test("A grid covers the whole display")
func wholeDisplay() {
    let geometry = OverlayGeometry(display: left)
    #expect(geometry.scope == .display)
    #expect(geometry.targetFrame == left.frame)
    #expect(geometry.partOfDisplay == .full)
}

@Test("A grid covers the part of a window that is on the display")
func windowAtTheEdge() throws {
    let geometry = try window(x: -600, y: 200, width: 700, height: 300)
    #expect(geometry.scope == .window)
    #expect(geometry.display == left)
    #expect(geometry.targetFrame == DesktopRect(x: -500, y: 200, width: 600, height: 300))
    #expect(geometry.partOfDisplay == NormalizedGridRect(x: 0, y: 0.125, width: 0.6, height: 0.375))
    #expect(geometry.desktopPoint(at: NormalizedGridPoint(x: 0.5, y: 0.5)) == DesktopPoint(x: -200, y: 350))
}

@Test("A window on two displays has no grid, whether or not they touch")
func windowOnTwoDisplays() {
    #expect(throws: RuntimeWindowFailure.spanningDisplays) { try window(x: 400, y: 350, width: 300, height: 400) }
    // Even if there is only a little of it on the second one.
    #expect(throws: RuntimeWindowFailure.spanningDisplays) { try window(x: 0, y: 350, width: 510, height: 400) }
    #expect(throws: RuntimeWindowFailure.spanningDisplays) { try window(x: 1_400, y: 350, width: 500, height: 400) }
    #expect(throws: RuntimeWindowFailure.spanningDisplays) { try window(x: 0, y: 350, width: 2_000, height: 400) }
}

@Test("No mode opens in a window on no display, or in one without a place")
func windowWithoutAPlace() {
    #expect(throws: RuntimeWindowFailure.unavailable) { try window(x: 1_550, y: 200, width: 100, height: 400) }
    #expect(throws: RuntimeWindowFailure.unavailable) { try window(x: 0, y: 200, width: 400, height: 0) }
    #expect(throws: RuntimeWindowFailure.unavailable) { try window(x: .nan, y: 200, width: 400, height: 400) }
}

// MARK: Between the grid and the desktop

@Test("A click in the grid lands at the nearest whole point of the display, where its mark is", arguments: [
    DesktopRect(x: 0, y: 0, width: 1_512, height: 982),
    DesktopRect(x: -2_560, y: -360, width: 2_560, height: 1_440),
    DesktopRect(x: 1_600, y: -240, width: 1_200, height: 1_920),
    DesktopRect(x: -1_728, y: -1_117, width: 1_728, height: 1_117),
])
func everyPoint(of frame: DesktopRect) {
    let geometry = OverlayGeometry(display: DisplayDescriptor(id: 1, frame: frame))
    var wrong: [NormalizedGridPoint] = []
    for row in 0..<64 {
        for column in 0..<64 {
            let point = GridField(column: column, of: 64, row: row, of: 64).center
            let place = geometry.desktopPoint(at: point), mark = geometry.mark(at: point)
            if !frame.contains(place) || place.x != place.x.rounded() || place.y != place.y.rounded()
                || abs(frame.x + point.x * frame.width - place.x) > 0.5
                || abs(frame.y + point.y * frame.height - place.y) > 0.5
                || geometry.gridPoint(at: place) != mark || geometry.desktopPoint(at: mark) != place {
                wrong.append(point)
            }
        }
    }
    #expect(wrong == [])
}

@Test("The edges of the grid still lie on the display")
func edgesOfTheGrid() {
    let geometry = OverlayGeometry(display: left)
    #expect(geometry.desktopPoint(at: NormalizedGridPoint(x: 0, y: 0)) == DesktopPoint(x: -500, y: 100))
    #expect(geometry.desktopPoint(at: NormalizedGridPoint(x: 1, y: 1)) == DesktopPoint(x: 499, y: 899))
    #expect(geometry.desktopPoint(at: NormalizedGridPoint(x: -2, y: 3)) == DesktopPoint(x: -500, y: 899))
    #expect(geometry.gridPoint(at: DesktopPoint(x: 500, y: 200)) == nil)
}

@Test("A control has its place in the grid as far as the grid covers it")
func controlsInTheGrid() {
    let geometry = OverlayGeometry(display: left)
    #expect(geometry.gridRect(over: DesktopRect(x: -250, y: 300, width: 500, height: 80))
        == NormalizedGridRect(x: 0.25, y: 0.25, width: 0.5, height: 0.1))
    #expect(geometry.gridRect(over: DesktopRect(x: -600, y: 100, width: 350, height: 80))
        == NormalizedGridRect(x: 0, y: 0, width: 0.25, height: 0.1))
    #expect(geometry.gridRect(over: right.frame) == nil)
    #expect(geometry.desktopRect(of: NormalizedGridRect(x: 0.25, y: 0.25, width: 0.5, height: 0.125))
        == DesktopRect(x: -250, y: 300, width: 500, height: 100))
}
