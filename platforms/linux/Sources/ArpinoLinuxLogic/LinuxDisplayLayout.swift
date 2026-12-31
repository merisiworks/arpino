import ArpinoWindowsLogic

/// One output as the compositor describes it (wl_output and xdg_output).
public struct LinuxOutput: Equatable, Sendable {
    /// Connector name, for example "DP-1".
    public var name: String
    /// The mode, before rotation.
    public var modeWidth: Int32
    public var modeHeight: Int32
    /// wl_output.transform: 0...3 quarter turns, plus 4 when flipped.
    public var transform: Int32
    /// Place and size in the compositor's logical space.
    public var logicalX: Int32
    public var logicalY: Int32
    public var logicalWidth: Int32
    public var logicalHeight: Int32

    public init(
        name: String, modeWidth: Int32, modeHeight: Int32, transform: Int32 = 0,
        logicalX: Int32, logicalY: Int32, logicalWidth: Int32, logicalHeight: Int32
    ) {
        self.name = name
        self.modeWidth = modeWidth
        self.modeHeight = modeHeight
        self.transform = transform
        self.logicalX = logicalX
        self.logicalY = logicalY
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
    }
}

/// Joins two spaces.
///
/// The compositor places outputs in one logical space (at 145% an output of
/// 3840 pixels is 2648 units wide). The shared logic works in physical pixels
/// on a virtual desktop, as Windows has it. So this builds such a desktop:
/// each output keeps its real pixel size, and its corner is moved far enough
/// that no two outputs overlap at any mix of scales. The desktop exists only
/// inside Arpino.
public struct LinuxDisplayLayout: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let output: LinuxOutput
        public let monitor: WindowsMonitorRecord
        /// Physical pixels per logical unit, exact to 1/120.
        public let scale: Double
    }

    public let entries: [Entry]
    /// The size the compositor stretches an absolute pointer over.
    public let logicalWidth: Int32
    public let logicalHeight: Int32

    /// A compositor point must name exactly one output. A partially applied
    /// monitor change and overlapping clones cannot establish that mapping.
    public init?(outputs: [LinuxOutput]) {
        // KWin normalizes the bounding rectangle to the origin. A partial
        // update with a displaced origin cannot safely use the absolute axes.
        guard outputs.map(\.logicalX).min() == 0, outputs.map(\.logicalY).min() == 0,
              Set(outputs.map { $0.name.lowercased() }).count == outputs.count
        else { return nil }
        var scales: [Double] = []
        var spread = 0.0
        for (index, output) in outputs.enumerated() {
            guard !output.name.isEmpty, (0...7).contains(output.transform),
                  let scale = Self.scale(of: output) else { return nil }
            for other in outputs[..<index] {
                guard output.logicalX + output.logicalWidth <= other.logicalX ||
                      other.logicalX + other.logicalWidth <= output.logicalX ||
                      output.logicalY + output.logicalHeight <= other.logicalY ||
                      other.logicalY + other.logicalHeight <= output.logicalY else { return nil }
            }
            scales.append(scale)
            let (width, height) = Self.pixelSize(of: output)
            spread = max(spread, scale, Double(width) / Double(output.logicalWidth),
                         Double(height) / Double(output.logicalHeight))
        }
        // Include rounded dimensions even for small or rotated outputs.
        spread *= 1.001
        // Wayland names no main output. The one at the layout's corner is it.
        let primary = outputs.indices.min {
            let (a, b) = (outputs[$0], outputs[$1])
            return (a.logicalY + a.logicalX, a.logicalX, a.name)
                < (b.logicalY + b.logicalX, b.logicalX, b.name)
        }
        var entries: [Entry] = []
        for (index, (output, scale)) in zip(outputs, scales).enumerated() {
            let (width, height) = Self.pixelSize(of: output)
            guard let left = Int32(exactly: (Double(output.logicalX) * spread).rounded(.up)),
                  let top = Int32(exactly: (Double(output.logicalY) * spread).rounded(.up)),
                  // Room for the sums and differences of places on this desktop.
                  abs(Double(left)) < Self.farthestPixel, abs(Double(top)) < Self.farthestPixel
            else { return nil }
            let rect = WindowsPixelRect(
                left: left, top: top, right: left + width, bottom: top + height)
            entries.append(Entry(
                output: output,
                monitor: WindowsMonitorRecord(
                    deviceName: output.name, monitorRect: rect, workRect: rect,
                    dpi: UInt32((scale * 96).rounded()), isPrimary: index == primary,
                    rotationDegrees: Int(output.transform & 3) * 90),
                scale: scale))
        }
        self.entries = entries
        logicalWidth = outputs.map { $0.logicalX + $0.logicalWidth }.max() ?? 0
        logicalHeight = outputs.map { $0.logicalY + $0.logicalHeight }.max() ?? 0
        guard logicalWidth > 0, logicalHeight > 0 else { return nil }
    }

    public var monitors: [WindowsMonitorRecord] { entries.map(\.monitor) }

    /// Bounding box of the invented pixel desktop.
    public var desktop: WindowsVirtualDesktop {
        let rects = entries.map(\.monitor.monitorRect)
        let left = rects.map(\.left).min() ?? 0, top = rects.map(\.top).min() ?? 0
        return WindowsVirtualDesktop(
            left: left, top: top,
            width: (rects.map(\.right).max() ?? 0) - left,
            height: (rects.map(\.bottom).max() ?? 0) - top)
    }

    /// Far beyond any real screen, and small enough that no sum of a few of
    /// them leaves the range of Int32.
    private static let longestSide: Int32 = 32_767
    private static let farthest: Int32 = 1_000_000
    /// The same for the place in pixels, which is `farthest` at any scale.
    private static let farthestPixel = 500_000_000.0

    private static func pixelSize(of output: LinuxOutput) -> (Int32, Int32) {
        output.transform & 1 == 0
            ? (output.modeWidth, output.modeHeight) : (output.modeHeight, output.modeWidth)
    }

    /// The compositor reports a rounded logical size. Scales are multiples of
    /// 1/120, so the nearest one that explains both sides is the real one.
    static func scale(of output: LinuxOutput) -> Double? {
        let (width, height) = pixelSize(of: output)
        let sizes = 1...longestSide, places = -farthest...farthest
        guard sizes.contains(width), sizes.contains(height), sizes.contains(output.logicalWidth),
              sizes.contains(output.logicalHeight), places.contains(output.logicalX),
              places.contains(output.logicalY)
        else { return nil }
        let ratio = Double(width) / Double(output.logicalWidth)
        let nearest = Int((ratio * 120).rounded())
        for step in [0, 1, -1, 2, -2, 3, -3] where nearest + step > 0 {
            let scale = Double(nearest + step) / 120
            if abs(Double(width) / scale - Double(output.logicalWidth)) < 1,
               abs(Double(height) / scale - Double(output.logicalHeight)) < 1 {
                return scale
            }
        }
        return nil
    }

    // MARK: Points

    /// The actual logical point the absolute mouse can reach in this pixel.
    public func logicalPoint(of pixel: WindowsPhysicalPixel) -> (x: Double, y: Double)? {
        guard let position = pointerPosition(of: pixel) else { return nil }
        return (position.x.logical, position.y.logical)
    }

    /// KWin rounds output sizes. At 175% for example, the centre of the last
    /// column of a 3840px display is exactly on the *next* display. Aim at the
    /// middle of the visible part of the pixel, then prove the device can
    /// represent a point there. Use the same result for hit testing and output.
    struct Axis {
        let value: Int32
        let logical: Double
        let adjacent: Int32?

        init?(pixel: Int32, scale: Double, origin: Int32, length: Int32, extent: Int32) {
            let start = Double(origin), end = Double(origin + length)
            let low = start + Double(pixel) / scale
            let high = min(end, start + Double(pixel + 1) / scale)
            let step = Double(extent) / (Double(LinuxPointerMapper.axisMaximum) + 1)
            guard low < high else { return nil }
            let first = (low / step).rounded(.up)
            let last = (high / step).rounded(.up) - 1
            let tick = min(last, max(first, ((low + high) / 2 / step).rounded()))
            let point = tick * step
            guard tick >= 0, tick <= Double(LinuxPointerMapper.axisMaximum),
                  point >= low, point < high else { return nil }
            value = Int32(tick)
            logical = point
            // On a repeated move the kernel needs one distinct sample. This
            // intermediate position must stay on the same display as well.
            if tick > 0, point - step >= start { adjacent = value - 1 }
            else if value < LinuxPointerMapper.axisMaximum, point + step < end { adjacent = value + 1 }
            else { adjacent = nil }
        }
    }

    func pointerPosition(of pixel: WindowsPhysicalPixel) -> (x: Axis, y: Axis)? {
        guard let entry = entries.first(where: {
            $0.monitor.monitorRect.contains(x: pixel.x, y: pixel.y)
        }) else { return nil }
        let rect = entry.monitor.monitorRect, output = entry.output
        guard let x = Axis(pixel: pixel.x - rect.left, scale: entry.scale, origin: output.logicalX,
                           length: output.logicalWidth, extent: logicalWidth),
              let y = Axis(pixel: pixel.y - rect.top, scale: entry.scale, origin: output.logicalY,
                           length: output.logicalHeight, extent: logicalHeight) else { return nil }
        return (x, y)
    }

    /// The pixel at a logical point, or nil outside every output.
    public func pixel(atLogicalX x: Int32, y: Int32) -> WindowsPhysicalPixel? {
        // The compositor rounds, so its last reading can be one past the edge.
        func distance(_ entry: Entry) -> Int64 {
            let o = entry.output
            let dx = Int64(x) - Int64(o.logicalX), dy = Int64(y) - Int64(o.logicalY)
            return max(0, -dx, dx - Int64(o.logicalWidth) + 1)
                + max(0, -dy, dy - Int64(o.logicalHeight) + 1)
        }
        guard let entry = entries.min(by: { distance($0) < distance($1) }), distance(entry) <= 2
        else { return nil }
        let rect = entry.monitor.monitorRect
        let px = rect.left + Int32((Double(x - entry.output.logicalX) * entry.scale).rounded(.down))
        let py = rect.top + Int32((Double(y - entry.output.logicalY) * entry.scale).rounded(.down))
        return WindowsPhysicalPixel(
            x: min(max(px, rect.left), rect.right - 1), y: min(max(py, rect.top), rect.bottom - 1))
    }
}
