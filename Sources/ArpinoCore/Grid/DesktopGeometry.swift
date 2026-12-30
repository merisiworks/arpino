import Foundation

/// A direction on the screen.
public enum Direction: CaseIterable, Sendable {
    case up, down, left, right
}

/// A place on the desktop, in points. The origin is the upper left corner of the display with the menu bar, and y grows
/// downward.
public struct DesktopPoint: Hashable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var isFinite: Bool { x.isFinite && y.isFinite }

    public func distance(to other: DesktopPoint) -> Double { hypot(other.x - x, other.y - y) }
}

public struct DesktopRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public var isFiniteAndPositive: Bool {
        maxX.isFinite && maxY.isFinite && maxX > x && maxY > y
    }

    /// The right and the lower edge do not count. On the desktop, they belong to the next display.
    public func contains(_ point: DesktopPoint) -> Bool {
        isFiniteAndPositive && point.x >= x && point.y >= y && point.x < maxX && point.y < maxY
    }

    /// Nil if the two have no area in common.
    public func intersection(_ other: DesktopRect) -> DesktopRect? {
        guard isFiniteAndPositive, other.isFiniteAndPositive else { return nil }
        let left = max(x, other.x), top = max(y, other.y)
        let right = min(maxX, other.maxX), bottom = min(maxY, other.maxY)
        guard right > left, bottom > top else { return nil }
        return DesktopRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    public func insetBy(dx: Double, dy: Double) -> DesktopRect {
        DesktopRect(x: x + dx, y: y + dy, width: width - 2 * dx, height: height - 2 * dy)
    }

    /// The whole point in this rectangle that is nearest to `point`. macOS moves the pointer only to whole points, so
    /// the overlay, the click and the check that macOS got it all use this one. Nil if `point` is not in the rectangle.
    public func wholePoint(nearest point: DesktopPoint) -> DesktopPoint? {
        contains(point) ? wholePoint(clamping: point) : nil
    }

    /// The same for a point that can also lie outside. Nil if there is no whole point in the rectangle.
    public func wholePoint(clamping point: DesktopPoint) -> DesktopPoint? {
        clampedToWholePoints(DesktopPoint(x: point.x.rounded(), y: point.y.rounded()))
    }

    /// The point so far away in this direction. At the edge, it stops at the last whole point of the rectangle.
    func point(_ direction: Direction, of start: DesktopPoint, by distance: Double) -> DesktopPoint {
        let end = switch direction {
        case .up: DesktopPoint(x: start.x, y: start.y - distance)
        case .down: DesktopPoint(x: start.x, y: start.y + distance)
        case .left: DesktopPoint(x: start.x - distance, y: start.y)
        case .right: DesktopPoint(x: start.x + distance, y: start.y)
        }
        return clampedToWholePoints(end) ?? start
    }

    /// Not beyond the first and the last whole point of the rectangle. Nil if it has none.
    private func clampedToWholePoints(_ point: DesktopPoint) -> DesktopPoint? {
        func clamped(_ value: Double, from start: Double, to end: Double) -> Double? {
            let first = start.rounded(.up), last = end.rounded(.up) - 1
            return first <= last ? min(max(value, first), last) : nil
        }
        guard let insideX = clamped(point.x, from: x, to: maxX), let insideY = clamped(point.y, from: y, to: maxY)
        else { return nil }
        return DesktopPoint(x: insideX, y: insideY)
    }

    /// This rectangle as a part of a larger one.
    func part(of whole: DesktopRect) -> NormalizedGridRect {
        NormalizedGridRect(
            x: (x - whole.x) / whole.width, y: (y - whole.y) / whole.height,
            width: width / whole.width, height: height / whole.height)
    }
}
