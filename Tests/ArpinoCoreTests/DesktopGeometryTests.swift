@testable import ArpinoCore
import Testing

@Test("The right and the lower edge of a rectangle belong to its neighbor")
func edgesHaveOneOwner() {
    // Four displays that meet at the origin.
    let rects = [(-800.0, -600.0), (0, -600), (-800, 0), (0, 0)].map { x, y in
        DesktopRect(x: x, y: y, width: 800, height: 600)
    }
    for (point, owner) in [
        (DesktopPoint(x: -0.000_001, y: -0.000_001), 0), (DesktopPoint(x: 0, y: -0.000_001), 1),
        (DesktopPoint(x: -0.000_001, y: 0), 2), (DesktopPoint(x: 0, y: 0), 3),
        (DesktopPoint(x: 799.999, y: 599.999), 3),
    ] {
        #expect(rects.indices.filter { rects[$0].contains(point) } == [owner])
    }
    for point in [DesktopPoint(x: 800, y: 0), DesktopPoint(x: 0, y: 600), DesktopPoint(x: -.infinity, y: 0),
                  DesktopPoint(x: .nan, y: 0)] {
        #expect(!rects.contains { $0.contains(point) })
    }
}

@Test("Two rectangles have an area in common, or nothing")
func intersections() {
    let rect = DesktopRect(x: 0, y: 0, width: 100, height: 100)
    #expect(rect.intersection(DesktopRect(x: -20, y: 40, width: 50, height: 200))
        == DesktopRect(x: 0, y: 40, width: 30, height: 60))
    #expect(rect.intersection(DesktopRect(x: 10, y: 10, width: 5, height: 5))
        == DesktopRect(x: 10, y: 10, width: 5, height: 5))
    #expect(rect.intersection(DesktopRect(x: 100, y: 0, width: 10, height: 10)) == nil)
    #expect(rect.intersection(DesktopRect(x: 0, y: 300, width: 10, height: 10)) == nil)
}

@Test("A rectangle that makes no sense contains nothing", arguments: [
    DesktopRect(x: 0, y: 0, width: 0, height: 100),
    DesktopRect(x: 0, y: 0, width: 100, height: -1),
    DesktopRect(x: .nan, y: 0, width: 100, height: 100),
    DesktopRect(x: 0, y: -.infinity, width: 100, height: 100),
    DesktopRect(x: 0, y: 0, width: .infinity, height: 100),
    DesktopRect(x: 0, y: 0, width: 100, height: .infinity),
    // The sum of two large numbers is infinite.
    DesktopRect(x: .greatestFiniteMagnitude, y: 0, width: .greatestFiniteMagnitude, height: 100),
])
func senselessRectangles(_ rect: DesktopRect) {
    #expect(!rect.isFiniteAndPositive && !rect.hasRoomForGrid)
    #expect(!rect.contains(DesktopPoint(x: rect.x, y: 1)))
    let display = DesktopRect(x: 0, y: 0, width: 100, height: 100)
    #expect(rect.intersection(display) == nil && display.intersection(rect) == nil)
    #expect(rect.wholePoint(nearest: DesktopPoint(x: 1, y: 1)) == nil)
}

@Test("The pointer goes to the nearest whole point in the rectangle")
func wholePoints() {
    let display = DesktopRect(x: 0, y: 0, width: 200, height: 100)
    #expect(display.wholePoint(nearest: DesktopPoint(x: 10.4, y: 10.5)) == DesktopPoint(x: 10, y: 11))
    // The nearest point is not on the display any more.
    #expect(display.wholePoint(nearest: DesktopPoint(x: 199.9, y: 99.9)) == DesktopPoint(x: 199, y: 99))

    let part = DesktopRect(x: -10.4, y: -5.7, width: 3.2, height: 2.5)
    #expect(part.wholePoint(nearest: DesktopPoint(x: -10.3, y: -5.6)) == DesktopPoint(x: -10, y: -5))
    #expect(part.wholePoint(nearest: DesktopPoint(x: -7.3, y: -3.3)) == DesktopPoint(x: -8, y: -4))
    #expect(part.wholePoint(nearest: DesktopPoint(x: -10.5, y: -5.6)) == nil)
    // From outside, the way ends at the edge.
    #expect(part.wholePoint(clamping: DesktopPoint(x: -20, y: 7.2)) == DesktopPoint(x: -10, y: -4))

    // Too small for a whole point.
    #expect(DesktopRect(x: -0.7, y: 0.2, width: 0.3, height: 0.3)
        .wholePoint(nearest: DesktopPoint(x: -0.65, y: 0.4)) == nil)
}

@Test("A step goes straight in its direction, and not beyond the last whole point of the rectangle")
func steps() {
    let display = DesktopRect(x: -200, y: 0, width: 200, height: 100), start = DesktopPoint(x: -50, y: 50)
    let directions = [Direction.up, .down, .left, .right]
    #expect(directions.map { display.point($0, of: start, by: 2.5) } == [
        DesktopPoint(x: -50, y: 47.5), DesktopPoint(x: -50, y: 52.5),
        DesktopPoint(x: -52.5, y: 50), DesktopPoint(x: -47.5, y: 50),
    ])
    #expect(directions.map { display.point($0, of: start, by: 500) } == [
        DesktopPoint(x: -50, y: 0), DesktopPoint(x: -50, y: 99),
        DesktopPoint(x: -200, y: 50), DesktopPoint(x: -1, y: 50),
    ])
}
