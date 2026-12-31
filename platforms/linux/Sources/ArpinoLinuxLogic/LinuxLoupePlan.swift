import ArpinoCore
import ArpinoWindowsLogic
import Foundation

/// KWin sends screen frames on damage. A still target may get just one frame.
/// Request a refresh once before treating silence as a lost source. Only a
/// new PipeWire sample can extend the deadline for the current picture.
package struct LinuxLoupeRefresh {
    package enum Step { case wait, paint, request, restoreGrid }

    private let start: UInt64
    private var painted: UInt64 = 0
    private var requested = false
    package private(set) var deadline: UInt64

    package init(start: UInt64) {
        self.start = start
        // Leave time for the transparent hole in the overlay to appear.
        deadline = start + 100_000_000
    }

    package mutating func step(now: UInt64, sample: UInt64) -> Step {
        let last = max(start, sample)
        let end = min(start + 30_000_000_000, last + 900_000_000)
        guard now < end else { return .restoreGrid }
        let refresh = last + 500_000_000
        if sample > painted {
            painted = sample
            requested = false
            deadline = min(refresh, end)
            return .paint
        }
        if !requested && now >= refresh {
            requested = true
            deadline = end
            return .request
        }
        deadline = requested ? end : min(refresh, end)
        return .wait
    }
}

/// Wayland's display stream includes our layer. Put the magnified view next
/// to the source and leave the source fully transparent. Never change the
/// grid engine, target coordinates, or the scale used by pointer output.
public struct LinuxLoupePlan: Equatable, Sendable {
    public let source: WindowsDrawRect
    public let destination: WindowsDrawRect
    public let display: UInt32
    public let width: Int32
    public let height: Int32

    public init?(_ frame: OverlayFrame, magnification: Double) {
        guard (1.1...2.5).contains(magnification), frame.geometry.scope == .display,
              frame.stage == .cellSelected, frame.quickMode == nil, frame.freeMode == nil,
              !frame.showsFaintSubgrid, frame.guidance?.proposedControl == nil,
              let cell = frame.subgridRegion, frame.visiblePart == cell,
              frame.layout.labelRows == 4, frame.layout.labelColumns == 4 else { return nil }
        let screen = frame.geometry.display
        let scale = screen.scaleFactor
        let w = (screen.frame.width * scale).rounded(), h = (screen.frame.height * scale).rounded()
        guard (1...32768).contains(w), (1...32768).contains(h), scale > 0 else { return nil }
        display = screen.id
        width = Int32(w)
        height = Int32(h)
        let x = (cell.x * w).rounded(), y = (cell.y * h).rounded()
        let sw = ((cell.x + cell.width) * w).rounded() - x, sh = ((cell.y + cell.height) * h).rounded() - y
        guard x >= 0, y >= 0, sw > 0, sh > 0, x + sw <= w, y + sh <= h else { return nil }
        source = .init(x: x, y: y, width: sw, height: sh)
        let dw = (sw * magnification).rounded(), dh = (sh * magnification).rounded()
        let gap = ceil(16 * scale), margin = ceil(6 * scale)
        let left = min(max(margin, x + ((sw - dw) / 2).rounded()), w - dw - margin)
        let top = y + sh + gap + dh <= h - margin ? y + sh + gap : y - gap - dh
        guard left >= margin, top >= margin, top + dh <= h - margin else { return nil }
        destination = .init(x: left, y: top, width: dw, height: dh)
    }
}
