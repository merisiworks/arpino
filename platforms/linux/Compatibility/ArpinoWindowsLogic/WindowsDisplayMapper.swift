import Foundation
import MerisiCore

// Coordinate convention (found in Core and the Mac catalog, mirrored here)
//
// Core's desktop space is y-down with the origin at the top-left of the
// primary display: `LiveDisplayCatalog.makeDescriptors` fills `frame` from
// `CGDisplayBounds` (Quartz global coordinates, y down, negative to the
// left/above), and `DesktopSpaceSnapshot.display(containing:)` /
// `selectedDisplay(at:)` (DisplayGeometry.swift, lines ~1005 and ~934) test a
// point against every display's `frame` in ONE shared space. Windows
// virtual-desktop coordinates have the same orientation (primary top-left at
// (0,0), y down, negative left/above), so no axis flip and no origin shift.
//
// Scale and mixed DPI
//
// The Mac states `frame` in points and carries the backing scale separately in
// `scaleFactor` (DisplayGeometry.swift, `DisplayDescriptor`). Windows monitors
// with different DPI have no single shared point space: scaling each origin by
// its own factor makes a 150% monitor overlap its 100% neighbour. So each
// display's `frame` keeps its PHYSICAL origin and takes its LOGICAL size
// (physical x 96 / dpi). That is always valid because the frame is a
// top-left sub-rectangle of a physical monitor rectangle, and Windows
// monitors never overlap. A high-DPI monitor leaves a gap (unclaimed logical
// space) to its right and below, which Core handles: a point in a gap picks
// the fallback display. Every logical point inside a frame converts to exactly
// one pixel on that monitor through `WindowsPixelTransform`:
//     pixel = physicalOrigin + floor((logical - origin) * dpi / 96)
// Core units (grid sizing, speeds) are thus in DIPs on every monitor, and
// `scaleFactor` = dpi / 96 matches the Mac's meaning (backing pixels per unit).
// `screenFrame` equals `frame`: Core reads only its size (field dimensions)
// and uses it as an identity stamp. The work rectangle is not used, as on the
// Mac, where the full display bounds are the actionable area.

/// An integer rectangle in physical virtual-desktop pixels, like Win32 `RECT`:
/// `right` and `bottom` are exclusive.
public struct WindowsPixelRect: Equatable, Sendable {
    public let left: Int32
    public let top: Int32
    public let right: Int32
    public let bottom: Int32

    public init(left: Int32, top: Int32, right: Int32, bottom: Int32) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    /// Width in pixels; 64-bit so extreme coordinates cannot overflow.
    public var width: Int64 { Int64(right) - Int64(left) }
    public var height: Int64 { Int64(bottom) - Int64(top) }
    public var hasPositiveSize: Bool { width > 0 && height > 0 }

    public func contains(x: Int32, y: Int32) -> Bool {
        x >= left && x < right && y >= top && y < bottom
    }
}

/// One monitor as the native side reads it (`GetMonitorInfo`, `GetDpiForMonitor`,
/// `EnumDisplaySettings`). Rectangles are physical pixels because the process
/// is Per-Monitor-V2 DPI aware.
public struct WindowsMonitorRecord: Equatable, Sendable {
    public let deviceName: String
    public let monitorRect: WindowsPixelRect
    public let workRect: WindowsPixelRect
    /// Effective DPI; 96 is 100%.
    public let dpi: UInt32
    public let isPrimary: Bool
    /// 0, 90, 180 or 270. Informational: the rectangles are already rotated.
    public let rotationDegrees: Int

    public init(
        deviceName: String,
        monitorRect: WindowsPixelRect,
        workRect: WindowsPixelRect,
        dpi: UInt32,
        isPrimary: Bool,
        rotationDegrees: Int
    ) {
        self.deviceName = deviceName
        self.monitorRect = monitorRect
        self.workRect = workRect
        self.dpi = dpi
        self.isPrimary = isPrimary
        self.rotationDegrees = rotationDegrees
    }
}

public struct WindowsPhysicalPixel: Equatable, Sendable {
    public let x: Int32
    public let y: Int32

    public init(x: Int32, y: Int32) {
        self.x = x
        self.y = y
    }
}

public enum WindowsDisplayMapper {
    /// The Core snapshot for these monitors, or nil when the list cannot be
    /// trusted: empty, a zero or negative rectangle, DPI 0, an unknown
    /// rotation, duplicate device names (case-insensitive, as Windows treats
    /// them), identifier collisions, or not exactly one primary.
    public static func snapshot(
        monitors: [WindowsMonitorRecord],
        generation: UInt64,
        desktopContextGeneration: UInt64
    ) -> DesktopSpaceSnapshot? {
        guard let entries = validatedEntries(monitors) else { return nil }

        var descriptors: [DisplayDescriptor] = []
        var fallbackID: UInt32?
        for entry in entries {
            let monitor = entry.monitor
            guard let rotation = DisplayRotation(rawValue: monitor.rotationDegrees) else {
                return nil
            }
            let frame = logicalFrame(of: monitor)
            let descriptor = DisplayDescriptor(
                id: entry.id,
                frame: frame,
                activeFrame: frame,
                screenFrame: frame,
                scaleFactor: Double(monitor.dpi) / 96,
                rotation: rotation,
                mirrorGroupID: nil
            )
            guard descriptor.isValid else { return nil }
            descriptors.append(descriptor)
            if monitor.isPrimary { fallbackID = entry.id }
        }
        // Same rule as the Mac catalog and Core's `logicalDisplays`.
        descriptors.sort {
            if $0.frame.x != $1.frame.x { return $0.frame.x < $1.frame.x }
            if $0.frame.y != $1.frame.y { return $0.frame.y < $1.frame.y }
            return $0.id < $1.id
        }

        let snapshot = DesktopSpaceSnapshot(
            generation: generation,
            desktopContextGeneration: desktopContextGeneration,
            displays: descriptors,
            selectedDisplayID: nil,
            fallbackDisplayID: fallbackID
        )
        return snapshot.fallbackDisplay == nil ? nil : snapshot
    }

    /// The stable Core identifier for a device name: FNV-1a over the lowercased
    /// UTF-8, never 0. Not `hashValue`, which changes on every launch.
    public static func displayID(deviceName: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in deviceName.lowercased().utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return hash == 0 ? 1 : hash
    }

    /// The transform for the display Core knows as `displayID`.
    public static func transform(
        forDisplayID displayID: UInt32,
        monitors: [WindowsMonitorRecord]
    ) -> WindowsPixelTransform? {
        guard let entries = validatedEntries(monitors),
            let entry = entries.first(where: { $0.id == displayID })
        else { return nil }
        return WindowsPixelTransform(monitor: entry.monitor)
    }

    /// The display whose physical rectangle holds this pixel. Rectangles are
    /// half-open, so a pixel on a shared edge belongs to exactly one display.
    public static func displayID(
        containingPixel pixel: WindowsPhysicalPixel,
        monitors: [WindowsMonitorRecord]
    ) -> UInt32? {
        guard let entries = validatedEntries(monitors) else { return nil }
        return entries.first(where: { $0.monitor.monitorRect.contains(x: pixel.x, y: pixel.y) })?.id
    }

    public static func logicalFrame(of monitor: WindowsMonitorRecord) -> DesktopRect {
        let scale = 96 / Double(monitor.dpi)
        return DesktopRect(
            x: Double(monitor.monitorRect.left),
            y: Double(monitor.monitorRect.top),
            width: Double(monitor.monitorRect.width) * scale,
            height: Double(monitor.monitorRect.height) * scale
        )
    }

    private struct Entry {
        let id: UInt32
        let monitor: WindowsMonitorRecord
    }

    private static func validatedEntries(_ monitors: [WindowsMonitorRecord]) -> [Entry]? {
        guard !monitors.isEmpty,
            monitors.filter(\.isPrimary).count == 1,
            monitors.allSatisfy({ $0.dpi > 0 && $0.monitorRect.hasPositiveSize })
        else { return nil }
        var seenNames = Set<String>()
        var seenIDs = Set<UInt32>()
        var entries: [Entry] = []
        for monitor in monitors {
            let id = displayID(deviceName: monitor.deviceName)
            guard seenNames.insert(monitor.deviceName.lowercased()).inserted,
                seenIDs.insert(id).inserted
            else { return nil }
            entries.append(Entry(id: id, monitor: monitor))
        }
        return entries
    }
}

/// Converts between Core's logical points on one display and physical pixels.
public struct WindowsPixelTransform: Sendable {
    public let monitorRect: WindowsPixelRect
    public let dpi: UInt32

    /// Nil for a rectangle without area or a DPI of 0.
    public init?(monitor: WindowsMonitorRecord) {
        guard monitor.dpi > 0, monitor.monitorRect.hasPositiveSize else { return nil }
        monitorRect = monitor.monitorRect
        dpi = monitor.dpi
    }

    /// The pixel that contains the logical point (floor), clamped to the
    /// monitor so a point on the right or bottom edge never lands on the
    /// neighbouring monitor. Nil for a non-finite point.
    public func physicalPixel(forLogical point: DesktopPoint) -> WindowsPhysicalPixel? {
        guard point.isFinite else { return nil }
        let factor = Double(dpi) / 96
        let dx = (point.x - Double(monitorRect.left)) * factor
        let dy = (point.y - Double(monitorRect.top)) * factor
        return WindowsPhysicalPixel(
            x: Self.clamped(Double(monitorRect.left) + dx.rounded(.down), monitorRect.left, monitorRect.right),
            y: Self.clamped(Double(monitorRect.top) + dy.rounded(.down), monitorRect.top, monitorRect.bottom)
        )
    }

    /// The logical point at the centre of a pixel, or nil for a pixel outside
    /// this monitor.
    public func logicalPoint(forPixel pixel: WindowsPhysicalPixel) -> DesktopPoint? {
        guard monitorRect.contains(x: pixel.x, y: pixel.y) else { return nil }
        let scale = 96 / Double(dpi)
        return DesktopPoint(
            x: Double(monitorRect.left) + (Double(Int64(pixel.x) - Int64(monitorRect.left)) + 0.5) * scale,
            y: Double(monitorRect.top) + (Double(Int64(pixel.y) - Int64(monitorRect.top)) + 0.5) * scale
        )
    }

    private static func clamped(_ value: Double, _ lower: Int32, _ upperExclusive: Int32) -> Int32 {
        Int32(min(max(value, Double(lower)), Double(upperExclusive) - 1))
    }
}
