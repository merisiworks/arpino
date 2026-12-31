import ArpinoCore
import ArpinoWindowsLogic
import Foundation

/// Give a reason for an unexpected close, even when no grid could open.
/// Only fixed strings reach the tray. Do not publish window or control names.
extension ClosingReason {
    var linuxNotice: String {
        switch self {
        case .window(.unavailable): "Arpino could not find a readable front window."
        case .window(.spanningDisplays): "The front window spans more than one display."
        case .window(.tooSmall): "The front window is too small for the grid."
        case .controlChanged: "Click cancelled. The control may have moved."
        case .clickCancelledByKey: "Click cancelled because another key was pressed."
        case .clickCancelledByScroll: "Click cancelled because the page scrolled."
        case .clickCancelledByAppChange: "Click cancelled because another app came to the front."
        case .clickCancelledByWindowChange: "Click cancelled. The front window changed or is covered."
        case .dragEndedByWindowChange: "Drag ended. The front window changed or is covered."
        case .dragEndedByMouse: "Drag ended because the mouse moved."
        case .keyClash(.scrollAndClick): "Free Mode closed. Scroll and click keys were held together."
        case .keyClash(.scrollAndDrag): "Free Mode closed. Scroll and drag keys were held together."
        case .pointerOnOtherDisplay: "Free Mode closed. The pointer moved to another display."
        case .pointerDidNotMove: "The pointer did not reach the target. An app may be holding it."
        case .clickWasCutShort: "Some clicks were skipped. Check the result before trying again."
        case .dragIsUncertain: "Drag ended. Check where the item was dropped."
        }
    }
}

enum LinuxClosingNotice {
    /// Position a compact message in physical pixels, on the pointer's
    /// display. Keep the pointer uncovered, even in a corner.
    static func draw(_ text: String, near pixel: WindowsPhysicalPixel, on monitor: WindowsMonitorRecord,
                     theme: VisualTheme) -> [WindowsDrawCommand] {
        let scale = Double(monitor.dpi) / 96
        let display = monitor.monitorRect
        let margin = 8 * scale, available = Double(display.width) - 2 * margin
        let x = Double(pixel.x) - Double(display.left), y = Double(pixel.y) - Double(display.top)
        let height = Double(display.height), width = Double(display.width)
        guard scale > 0, available >= 200 * scale, height >= 180 * scale,
              x >= 0, y >= 0, x < width, y < height else { return [] }
        let size = min(17, max(13, theme.fontSize)) * scale
        let w = min(available, 400 * scale, Double(text.count) * size * 0.62 + 24 * scale)
        let lines = ceil(Double(text.count) * size * 0.62 / max(1, w - 24 * scale))
        let h = size * 1.42 * min(4, lines) + 14 * scale
        let left = min(width - margin - w, max(margin, x + 16 * scale))
        let below = y + 20 * scale, above = y - 20 * scale - h
        let top = below + h <= height - margin ? below : above
        guard top >= margin else { return [] }
        let rect = WindowsDrawRect(x: left, y: top, width: w, height: h)
        let inset = WindowsDrawRect(x: left + 9 * scale, y: top + 4 * scale, width: w - 18 * scale, height: h - 8 * scale)
        func ink(_ color: ThemeColor) -> WindowsDrawColor {
            .init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        }
        return [
            .fillRoundedRect(rect: rect, radius: 9 * scale, color: ink(theme.plate(.labelPlate))),
            .strokeRoundedRect(rect: rect, radius: 9 * scale, width: scale, color: ink(theme.color(.outline))),
            .text(.init(string: text, fontRole: .systemCompact, sizePixels: size, weight: 600, box: inset,
                        horizontalAlignment: .center, verticalAlignment: .center, color: ink(theme.color(.status)),
                        wraps: true, minimumSizePixels: 11 * scale, backingColor: nil))
        ]
    }
}
