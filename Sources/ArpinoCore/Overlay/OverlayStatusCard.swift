/// The card that carries the status of a window. The overlay draws it, and the labels of Quick Mode leave room for it,
/// so both use the sizes from here.
public enum OverlayStatusCard {
    /// It stays the same while the person types.
    public enum Place: Equatable, Sendable {
        /// Next to the window, where the card covers nothing of it.
        case above, below, left, right
        /// For a window that fills its display.
        case inside(OverlayCorner)
    }

    /// The text has the size of the labels, but it stays readable with small ones and does not fill the screen with
    /// large ones.
    public static let fontSizes = 11.0...28.0
    /// What the card adds to its text, on both sides together.
    public static let padding = 16.0
    /// The space between the card and the window beside it, and between the card and the edges of the display.
    public static let gap = 8.0
    /// The space between a card in a corner and the edges of the window.
    public static let margin = (x: 12.0, y: 8.0)

    /// How wide the text may be in a window, or in the free part of the display for a card next to the window.
    public static func widestText(in width: Double) -> Double { min(650, max(200, width - 110)) }

    /// The place without labels. If the window fills its display, another corner can be better for its labels.
    public static func usualPlace(for geometry: OverlayGeometry, fontSize: Double) -> Place {
        let window = geometry.targetFrame, display = geometry.display.frame
        // Nobody could read a card behind the camera housing.
        let top = geometry.display.cameraHousing?.maxY ?? display.y
        // A display has room for every status in two lines.
        let needed = height(lines: 2, fontSize: fontSize) + 2 * gap
        if window.y - top >= needed { return .above }
        if display.maxY - window.maxY >= needed { return .below }
        // A narrow window would cut the card off.
        if window.width >= widestText(in: window.width) + padding + 2 * margin.x { return .inside(.bottomRight) }
        return display.maxX - window.maxX >= window.x - display.x ? .right : .left
    }

    /// The part of the window that the card covers with the longest of these texts, and a bit of space around it.
    static func area(
        for texts: [String], in corner: OverlayCorner, of window: DesktopRect, fontSize: Double
    ) -> DesktopRect {
        let textWidth = widestText(in: window.width), width = textWidth + padding
        let lines = texts.map { self.lines(of: $0, width: textWidth) }.max() ?? 1
        let height = height(lines: lines, fontSize: fontSize)
        return DesktopRect(
            x: corner.isLeft ? window.x + margin.x : window.maxX - margin.x - width,
            y: corner.isTop ? window.y + margin.y : max(window.y, window.maxY - margin.y - height),
            width: width, height: height
        ).insetBy(dx: -2, dy: -2)
    }

    /// Up to two lines have the largest font size at which they fit. More lines always have the smallest one.
    private static func height(lines: Int, fontSize: Double) -> Double {
        let largest = min(max(fontSize, fontSizes.lowerBound), fontSizes.upperBound)
        return (max(2 * largest, Double(lines) * fontSizes.lowerBound) * 1.25).rounded(.up) + padding
    }

    /// At least as many lines as this text needs in the smallest size. A line ends only between two parts.
    private static func lines(of text: String, width: Double) -> Int {
        var lines = 1, used = 0.0
        for part in text.split(separator: "·") {
            // Most letters are narrower than this, and the sum counts.
            let length = Double(part.count + 1) * 0.62 * fontSizes.lowerBound
            if used + length > width { (lines, used) = (lines + 1, 0) }
            used += length
        }
        return lines
    }
}
