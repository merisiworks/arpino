/// What a mode covers.
public enum OverlayScope: Hashable, Sendable {
    /// The display with the pointer, or the one that the person went to from there.
    case display
    case window
}

/// The place of an open mode: a whole display, or the front window. When the person goes to another display, or when
/// the front window changes, the mode gets a new one. A change of the displays closes the mode.
public struct OverlayGeometry: Equatable, Sendable {
    public let display: DisplayDescriptor
    /// The place that the grid covers: the display, or the part of the window that is on it.
    public let targetFrame: DesktopRect
    /// Tells one front window from the next. Nil for a display.
    public let windowNumber: UInt64?

    public init(display: DisplayDescriptor) {
        self.display = display
        targetFrame = display.frame
        windowNumber = nil
    }

    /// The front window. The overlay cannot cover a window that lies on two displays. The grid also needs some room,
    /// see `hasRoomForGrid`, but Quick Mode labels the one entry of a small menu too.
    public init(
        window number: UInt64, frame: DesktopRect, on displays: DisplaySnapshot
    ) throws(RuntimeWindowFailure) {
        let parts = displays.displays.compactMap { display in frame.intersection(display.frame).map { (display, $0) } }
        guard parts.count < 2 else { throw .spanningDisplays }
        guard let (display, visible) = parts.first, visible.isFiniteAndPositive else { throw .unavailable }
        self.display = display
        targetFrame = visible
        windowNumber = number
    }

    public var scope: OverlayScope { windowNumber == nil ? .display : .window }

    /// The part of the display that the grid covers.
    var partOfDisplay: NormalizedGridRect { targetFrame.part(of: display.frame) }

    // MARK: Between the grid and the desktop

    /// Where a click at a point of the grid lands: at the nearest whole point that the grid covers, because macOS moves
    /// the pointer only to whole points. The overlay marks this one, and the front window is asked about this one.
    func desktopPoint(at point: NormalizedGridPoint) -> DesktopPoint {
        // A point on the right or the lower edge still lies inside.
        func place(_ part: Double, from start: Double, length: Double) -> Double {
            min(start + min(max(part, 0), 1) * length, (start + length).nextDown)
        }
        let exact = DesktopPoint(
            x: place(point.x, from: targetFrame.x, length: targetFrame.width),
            y: place(point.y, from: targetFrame.y, length: targetFrame.height))
        return targetFrame.wholePoint(nearest: exact) ?? exact
    }

    /// The place of a part of the grid. The grid of a window can have 13 columns, and then the exact edges of a cell
    /// are no round numbers. In 64ths of a point they add up without an error, so every later comparison finds the cell
    /// inside its window.
    func desktopRect(of region: NormalizedGridRect) -> DesktopRect {
        func edge(_ part: Double, from start: Double, length: Double) -> Double {
            ((start + part * length) * 64).rounded() / 64
        }
        let left = edge(region.x, from: targetFrame.x, length: targetFrame.width)
        let right = edge(region.x + region.width, from: targetFrame.x, length: targetFrame.width)
        let top = edge(region.y, from: targetFrame.y, length: targetFrame.height)
        let bottom = edge(region.y + region.height, from: targetFrame.y, length: targetFrame.height)
        return DesktopRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Nil if the grid does not cover this place.
    func gridPoint(at point: DesktopPoint) -> NormalizedGridPoint? {
        guard targetFrame.contains(point) else { return nil }
        return NormalizedGridPoint(
            x: (point.x - targetFrame.x) / targetFrame.width, y: (point.y - targetFrame.y) / targetFrame.height)
    }

    /// The part of the grid that lies over this place. Nil if there is none.
    func gridRect(over place: DesktopRect) -> NormalizedGridRect? {
        place.intersection(targetFrame)?.part(of: targetFrame)
    }

    /// The mark of the overlay for a point of the grid: the place where a click there lands.
    func mark(at point: NormalizedGridPoint) -> NormalizedGridPoint { gridPoint(at: desktopPoint(at: point)) ?? point }
}

extension DesktopRect {
    /// In a smaller place, nobody could read the keys of a grid.
    var hasRoomForGrid: Bool { isFiniteAndPositive && width > 36 && height > 36 }
}
