import ArpinoWindowsLogic
import MerisiCore

struct LinuxObservedWindow: Sendable {
    let geometry: LinuxWindowGeometry
    let client: LinuxWindowClient
    let current: @Sendable () -> Bool

    /// Gecko measures extents from the entire Wayland buffer, including
    /// the shadow. Both origins come from KWin, never from page content.
    private var inset: DesktopPoint {
        DesktopPoint(x: client.frame.x - client.bufferOrigin.x, y: client.frame.y - client.bufferOrigin.y)
    }

    func matchesRoot(_ frame: DesktopRect, gecko: Bool) -> Bool {
        // AT-SPI rounds to integer logical units. Allow only that rounding.
        guard frame.isFiniteAndPositive, abs(frame.width - client.frame.width) < 1,
              abs(frame.height - client.frame.height) < 1 else { return false }
        guard gecko else { return frame.x == 0 && frame.y == 0 }
        return frame.x >= 0 && frame.y >= 0 && abs(frame.x - inset.x) < 1 && abs(frame.y - inset.y) < 1
    }

    /// Convert AT-SPI window-relative coordinates to the same display
    /// projection as Window Grid. Never infer a global origin from AT-SPI.
    func project(_ bounds: DesktopRect, gecko: Bool = false) -> DesktopRect? {
        let relative = gecko ? DesktopRect(x: bounds.x - inset.x, y: bounds.y - inset.y,
                                           width: bounds.width, height: bounds.height) : bounds
        let entry = geometry.entry
        let display = WindowsDisplayMapper.logicalFrame(of: entry.monitor)
        let scale = entry.scale * 96 / Double(entry.monitor.dpi)
        let client = client.frame
        guard relative.isFiniteAndPositive,
              let visible = relative.intersection(DesktopRect(x: 0, y: 0, width: client.width, height: client.height))
        else { return nil }
        return DesktopRect(
            x: display.x + (client.x + visible.x - Double(entry.output.logicalX)) * scale,
            y: display.y + (client.y + visible.y - Double(entry.output.logicalY)) * scale,
            width: visible.width * scale, height: visible.height * scale)
            .intersection(geometry.targetFrame)
    }

    func hitPoint(_ target: DesktopPoint, in bounds: DesktopRect, gecko: Bool) -> DesktopPoint? {
        guard let point = geometry.destination(target), client.frame.contains(point) else { return nil }
        if gecko {
            // Gecko returns logical extents but GetAccessibleAtPoint takes
            // device pixels. Check the actual pointer destination before
            // converting it. Never retry a mismatch at another point.
            let logical = DesktopPoint(x: point.x - client.bufferOrigin.x, y: point.y - client.bufferOrigin.y)
            guard bounds.contains(logical) else { return nil }
            let scale = geometry.entry.scale
            return DesktopPoint(x: (logical.x * scale).rounded(.down), y: (logical.y * scale).rounded(.down))
        }
        let local = DesktopPoint(x: (point.x.rounded() - client.frame.x).rounded(),
                                 y: (point.y.rounded() - client.frame.y).rounded())
        return bounds.contains(local) ? local : nil
    }
}

/// KWin puts windows in Wayland logical coordinates. Core uses the shared
/// monitor mapper, whose origins are in a synthetic pixel desktop and whose
/// sizes use integer DPI. Convert only after choosing a single real output.
struct LinuxWindowGeometry: Sendable {
    let layout: LinuxDisplayLayout
    let frame: DesktopRect
    let entry: LinuxDisplayLayout.Entry
    let authority: OverlayGeometryAuthority
    let targetFrame: DesktopRect

    enum Resolution {
        case available(LinuxWindowGeometry)
        case failure(RuntimeWindowFailure)
    }

    static func resolve(
        frame: DesktopRect, layout: LinuxDisplayLayout, snapshot: DesktopSpaceSnapshot, id: Int32
    ) -> Resolution {
        guard id > 0, frame.isFiniteAndPositive,
              let fresh = WindowsDisplayMapper.snapshot(
                monitors: layout.monitors, generation: snapshot.generation,
                desktopContextGeneration: snapshot.desktopContextGeneration),
              fresh.displays == snapshot.displays, fresh.fallbackDisplayID == snapshot.fallbackDisplayID
        else { return .failure(.unavailable) }
        let visible = layout.entries.compactMap { entry -> (LinuxDisplayLayout.Entry, DesktopRect)? in
            let output = entry.output
            let screen = DesktopRect(
                x: Double(output.logicalX), y: Double(output.logicalY),
                width: Double(output.logicalWidth), height: Double(output.logicalHeight))
            return screen.intersection(frame).map { (entry, $0) }
        }
        guard let (entry, clipped) = visible.first else { return .failure(.unavailable) }
        guard visible.count == 1 else { return .failure(.spanningDisplays) }

        let display = WindowsDisplayMapper.logicalFrame(of: entry.monitor)
        let scale = entry.scale * 96 / Double(entry.monitor.dpi)
        let x = Double(entry.output.logicalX), y = Double(entry.output.logicalY)
        let bounds = DesktopRect(
            x: display.x + (clipped.x - x) * scale,
            y: display.y + (clipped.y - y) * scale,
            width: clipped.width * scale, height: clipped.height * scale)
        guard let target = display.intersection(bounds) else { return .failure(.unavailable) }
        let candidate = ActiveWindowGeometryCandidate(
            identity: ActiveWindowGeometryIdentity(UInt64(id)), generation: snapshot.generation,
            displayGeneration: snapshot.generation, desktopContextGeneration: snapshot.desktopContextGeneration,
            state: .eligible, bounds: target)
        let authority = OverlayGeometryAuthority.activeWindow(generation: snapshot.generation, candidate: candidate)
        guard case .resolved(let resolved) = authority.resolve(in: snapshot, pointerLocation: nil),
              resolved.display.id == WindowsDisplayMapper.displayID(deviceName: entry.output.name)
        else { return .failure(.unavailable) }
        return .available(Self(layout: layout, frame: frame, entry: entry, authority: authority, targetFrame: target))
    }

    /// Check the representable point the pointer planner will actually send.
    /// A rounded edge must never grant permission on a neighbouring window.
    func destination(_ point: DesktopPoint) -> DesktopPoint? {
        guard targetFrame.contains(point), let transform = WindowsPixelTransform(monitor: entry.monitor),
              let pixel = transform.physicalPixel(forLogical: point) else { return nil }
        return destination(pixel)
    }

    func destination(_ pixel: WindowsPhysicalPixel) -> DesktopPoint? {
        guard entry.monitor.monitorRect.contains(x: pixel.x, y: pixel.y),
              let logical = layout.logicalPoint(of: pixel) else { return nil }
        let point = DesktopPoint(x: logical.x, y: logical.y)
        return frame.contains(point) ? point : nil
    }
}
