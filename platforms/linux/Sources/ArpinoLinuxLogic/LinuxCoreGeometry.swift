import ArpinoCore
import ArpinoWindowsLogic
import MerisiCore

// Wayland, AT-SPI and the existing Linux cursor reader use the same
// per-monitor coordinates. Convert at the edge, never scale the whole desktop.
extension ArpinoCore.DesktopPoint {
    init(_ point: MerisiCore.DesktopPoint) { self.init(x: point.x, y: point.y) }
    var host: MerisiCore.DesktopPoint { .init(x: x, y: y) }
}

extension ArpinoCore.DesktopRect {
    init(_ rect: MerisiCore.DesktopRect) {
        self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
    var host: MerisiCore.DesktopRect { .init(x: x, y: y, width: width, height: height) }
}

package enum LinuxCoreGeometry {
    package static func displays(_ monitors: [WindowsMonitorRecord], generation: UInt64) -> ArpinoCore.DisplaySnapshot {
        guard WindowsDisplayMapper.snapshot(monitors: monitors, generation: generation, desktopContextGeneration: 1) != nil
        else { return .init(generation: generation, displays: []) }
        let displays = monitors.map { monitor in
            ArpinoCore.DisplayDescriptor(
                id: WindowsDisplayMapper.displayID(deviceName: monitor.deviceName),
                frame: .init(WindowsDisplayMapper.logicalFrame(of: monitor)), scaleFactor: Double(monitor.dpi) / 96)
        }
        return .init(generation: generation, displays: displays, mainDisplayID: monitors.first(where: \.isPrimary)
            .map { WindowsDisplayMapper.displayID(deviceName: $0.deviceName) })
    }

    static func point(_ pixel: WindowsPhysicalPixel, in monitors: [WindowsMonitorRecord]) -> ArpinoCore.DesktopPoint? {
        guard let id = WindowsDisplayMapper.displayID(containingPixel: pixel, monitors: monitors),
              let transform = WindowsDisplayMapper.transform(forDisplayID: id, monitors: monitors) else { return nil }
        return transform.logicalPoint(forPixel: pixel).map(ArpinoCore.DesktopPoint.init)
    }

    /// Free Mode adds the next step to the previous whole logical point.
    /// At 100% a pixel center such as 25.5 rounds to 26 on every sample.
    /// At fractional scales a nonintegral read also discards subpoint travel.
    /// Recover the whole point only when it maps back to this very pixel.
    /// The submission probe still checks the actual pixel center via point().
    static func cursorPoint(_ pixel: WindowsPhysicalPixel, in monitors: [WindowsMonitorRecord]) -> ArpinoCore.DesktopPoint? {
        guard let center = point(pixel, in: monitors) else { return nil }
        let lower = ArpinoCore.DesktopPoint(x: center.x.rounded(.down), y: center.y.rounded(.down))
        let low = self.pixel(lower, in: monitors)
        if low == pixel { return lower }
        // One axis can be between logical points while the other one is
        // exact. Check them separately, including at the last column/row.
        let right = ArpinoCore.DesktopPoint(x: center.x.rounded(.up), y: center.y)
        let below = ArpinoCore.DesktopPoint(x: center.x, y: center.y.rounded(.up))
        let x = low?.x == pixel.x ? lower.x : self.pixel(right, in: monitors) == pixel ? right.x : center.x
        let y = low?.y == pixel.y ? lower.y : self.pixel(below, in: monitors) == pixel ? below.y : center.y
        return .init(x: x, y: y)
    }

    static func pixel(_ point: ArpinoCore.DesktopPoint, in monitors: [WindowsMonitorRecord]) -> WindowsPhysicalPixel? {
        guard let monitor = monitors.first(where: {
            ArpinoCore.DesktopRect(WindowsDisplayMapper.logicalFrame(of: $0)).contains(point)
        }) else { return nil }
        return WindowsPixelTransform(monitor: monitor)?.physicalPixel(forLogical: point.host)
    }
}
