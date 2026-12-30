import AppKit
import ArpinoCore

/// A display as AppKit reports it now.
struct OverlayDisplay: Equatable {
    let displayID: UInt32
    /// In AppKit's coordinates, with y growing upward.
    let panelFrame: NSRect
    let scaleFactor: Double

    init?(displayID: UInt32, panelFrame: NSRect, scaleFactor: Double) {
        guard displayID != 0, DesktopRect(panelFrame).isFiniteAndPositive, scaleFactor.isFinite, scaleFactor > 0
        else { return nil }
        self.displayID = displayID
        self.panelFrame = panelFrame
        self.scaleFactor = scaleFactor
    }

    init?(screenNumber: NSNumber?, panelFrame: NSRect, scaleFactor: Double) {
        guard let displayID = NativeDisplayIDParser.parse(screenNumber) else { return nil }
        self.init(displayID: displayID, panelFrame: panelFrame, scaleFactor: scaleFactor)
    }

    /// Where a point of AppKit's desktop lies on this display, from its top left.
    func place(of point: NSPoint) -> CGPoint {
        CGPoint(x: point.x - panelFrame.minX, y: panelFrame.maxY - point.y)
    }

    /// All connected displays, or none if macOS does not describe one of them completely.
    @MainActor
    static func connected() -> [OverlayDisplay] {
        var displays: [OverlayDisplay] = []
        for screen in NSScreen.screens {
            guard let display = OverlayDisplay(
                screenNumber: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                panelFrame: screen.frame,
                scaleFactor: Double(screen.backingScaleFactor)
            ) else { return [] }
            displays.append(display)
        }
        return displays
    }
}

extension [OverlayDisplay] {
    /// The display that the frame was made for. Nil if it has another place, size or scale by now, and also if macOS
    /// reports its number twice.
    func display(of frame: OverlayFrame) -> OverlayDisplay? {
        let planned = frame.geometry.display, matches = filter { $0.displayID == planned.id }
        guard matches.count == 1, let display = matches.first, display.scaleFactor == planned.scaleFactor,
              DesktopRect(display.panelFrame) == planned.screenFrame else { return nil }
        return display
    }
}

private extension DesktopRect {
    init(_ frame: NSRect) {
        self.init(
            x: Double(frame.minX), y: Double(frame.minY), width: Double(frame.width), height: Double(frame.height))
    }
}
