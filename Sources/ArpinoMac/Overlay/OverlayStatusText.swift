import AppKit
import ArpinoCore
import QuartzCore

/// A status text as layers: the line alone, or a card with the line in its middle.
@MainActor
struct OverlayStatusText {
    let text: String
    let theme: VisualTheme
    /// Pixels for each point.
    let scale: CGFloat

    private static let smallestFontSize = OverlayStatusCard.fontSizes.lowerBound
    private var largestFontSize: CGFloat {
        min(max(theme.fontSize, Self.smallestFontSize), OverlayStatusCard.fontSizes.upperBound)
    }
    private var configuredFont: NSFont { .systemFont(ofSize: largestFontSize, weight: .semibold) }

    /// The layer of a status is larger than its text: on the left and at the bottom.
    static let spare = CGSize(width: 6, height: 4)

    /// The text in a layer that is no larger than this, and no wider than the text. If one line of the configured size
    /// is too large, the text gets a second line or a smaller font.
    func makeLine(width: CGFloat, height: CGFloat = .infinity) -> CATextLayer {
        let room = CGSize(width: width - 4, height: height - Self.spare.height)
        let oneLine = CGSize(
            width: ceil(configuredFont.width(of: text)), height: ceil(lineHeight(of: configuredFont)))
        let wraps = oneLine.width > room.width || oneLine.height > room.height
        let shown = wraps ? breakingBetweenParts(width: room.width) : text
        let (fontSize, size) = wraps ? fit(shown, in: room) : (largestFontSize, oneLine)

        let line = CATextLayer()
        line.name = OverlayLayerName.status
        line.string = shown
        line.alignmentMode = .right
        line.foregroundColor = theme.color(.status).cgColor
        line.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        line.fontSize = fontSize
        line.isWrapped = wraps
        line.truncationMode = .none
        line.contentsScale = scale
        line.frame.size = CGSize(
            width: min(width, size.width + Self.spare.width), height: size.height + Self.spare.height)
        return line
    }

    /// A card with the text in its middle, in lines of at most this width.
    func makeCard(width: CGFloat) -> CALayer {
        let line = makeLine(width: width), card = CALayer()
        card.name = OverlayLayerName.statusCard
        card.backgroundColor = theme.plate(.labelPlate).cgColor
        card.cornerRadius = 8
        line.foregroundColor = theme.color(.labels).cgColor
        // With the spare room of its layer, the text has the same space on both sides, and above and below.
        line.frame.origin = CGPoint(x: 5, y: 8)
        card.frame.size = CGSize(
            width: line.frame.width + OverlayStatusCard.padding,
            height: line.frame.height + OverlayStatusCard.padding - Self.spare.height)
        card.addSublayer(line)
        return card
    }

    // MARK: Layout

    /// The text with line breaks only after a dot, never inside a part such as "G grid". Only a part that needs more
    /// than one line itself may break.
    private func breakingBetweenParts(width: CGFloat) -> String {
        text.components(separatedBy: " · ").map { part in
            let fits = configuredFont.width(of: "\(part) ·") <= width
            return fits ? part.replacingOccurrences(of: " ", with: "\u{A0}") : part
        }.joined(separator: "\u{A0}· ")
    }

    /// The largest font size at which the text fits into the room and needs no more than two lines. If there is none,
    /// the smallest one, with as many lines as the text needs.
    private func fit(_ text: String, in room: CGSize) -> (fontSize: CGFloat, size: CGSize) {
        for fontSize in stride(from: largestFontSize, through: Self.smallestFontSize, by: -0.5) {
            let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
            let size = size(of: text, font: font, width: room.width)
            if size.width <= room.width,
               size.height <= min(room.height, ceil(font.boundingRectForFont.height) * 2) {
                return (fontSize, size)
            }
        }
        let font = NSFont.systemFont(ofSize: Self.smallestFontSize, weight: .semibold)
        return (Self.smallestFontSize, size(of: text, font: font, width: room.width))
    }

    private func size(of text: String, font: NSFont, width: CGFloat) -> CGSize {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        paragraph.lineBreakMode = .byWordWrapping
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph])
        // `boundingRect` rounds the height of each line, and the layer does not. Without the difference, the tail of a
        // "y" could stick out of the card.
        let line = lineHeight(of: font), lines = (bounds.height / line).rounded()
        return CGSize(width: ceil(bounds.width), height: ceil(max(bounds.height, lines * line)))
    }

    /// From one line to the next, as the layer draws them.
    private func lineHeight(of font: NSFont) -> CGFloat { font.ascender - font.descender + font.leading }
}
