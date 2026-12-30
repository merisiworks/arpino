import AppKit
import ArpinoCore
import QuartzCore

/// The corners in which the status and the badge lie. They stay there while the person aims at one target, so that
/// nothing jumps back and forth. Nil is the usual corner.
struct OverlayCorners {
    var isFreeMode = false
    var status: OverlayCorner?
    var badge: OverlayCorner?

    /// The corners with which the drawing of `frame` begins. The whole grid starts a new target. Free Mode has usual
    /// corners of its own.
    func kept(for frame: OverlayFrame) -> OverlayCorners {
        let isFreeMode = frame.freeMode != nil
        guard isFreeMode == self.isFreeMode, frame.content != .grid(.fullGrid) else {
            return OverlayCorners(isFreeMode: isFreeMode)
        }
        return self
    }
}

extension OverlayDrawing {
    /// The line that says what the keys do now. For the grid of a window it lies next to that window, if there is room.
    mutating func addStatus() {
        let text = frame.visibleStatusText
        guard !text.isEmpty else { return }
        let place = OverlayStatusCard.usualPlace(for: frame.geometry, fontSize: theme.fontSize)
        guard case .inside = place else { return addStatusCard(text, at: place) }
        let card: CALayer, margin: CGSize
        if visibleGrid == field {
            card = makeStatusPlate(text)
            // The plate lies on the line between two rows, and ends where the labels of the last column end.
            margin = CGSize(
                width: (labelCell.width - labelSize.width) / 2, height: labelCell.height - card.bounds.height / 2)
        } else {
            card = makeStatusCard(text, on: field)
            margin = Self.statusMargin
        }
        statusCard = card
        // Nobody could read the part of a card behind the camera housing.
        if let housing = frame.geometry.cameraHousing(in: root.bounds.size) { keptFree.append(housing) }
        corners.status = add(
            card, to: corners.status ?? (frame.freeMode == nil ? .bottomRight : .topRight), margin: margin)
    }

    /// The short label in the corner, such as "HOLDING".
    mutating func addBadge() {
        guard let text = frame.badge else { return }
        let font = NSFont.systemFont(ofSize: 13, weight: .bold)
        let size = CGSize(width: max(64, ceil(font.width(of: text)) + 16), height: 26)
        let badge = makePlate(
            text, name: OverlayLayerName.badge, frame: CGRect(origin: .zero, size: size), font: font,
            cornerRadius: 7, foreground: .outline, fill: .border)
        corners.badge = add(badge, to: corners.badge ?? .topLeft, margin: CGSize(width: 12, height: 12))
    }

    func status(_ text: String) -> OverlayStatusText {
        OverlayStatusText(text: text, theme: theme, scale: scale)
    }

    // MARK: Corners

    private static let statusMargin = CGSize(width: OverlayStatusCard.margin.x, height: OverlayStatusCard.margin.y)

    /// Where something of this size lies in a corner of the window. If the window is too low for it, its top stays
    /// visible.
    private func place(_ size: CGSize, in corner: OverlayCorner, margin: CGSize) -> CGRect {
        let origin = CGPoint(
            x: corner.isLeft ? field.minX + margin.width : field.maxX - margin.width - size.width,
            y: corner.isTop ? field.minY + margin.height : max(field.minY, field.maxY - margin.height - size.height))
        return CGRect(origin: onPixels(origin), size: size)
    }

    /// Puts a layer into this corner, or into another one where it covers less of `keptFree`. Returns that corner.
    private mutating func add(_ layer: CALayer, to start: OverlayCorner, margin: CGSize) -> OverlayCorner {
        var best = (corner: start, place: place(layer.bounds.size, in: start, margin: margin))
        for corner in start.others {
            let place = place(layer.bounds.size, in: corner, margin: margin)
            if covered(by: place) < covered(by: best.place) { best = (corner, place) }
        }
        layer.frame = best.place
        window.addSublayer(layer)
        keptFree.append(best.place)
        return best.corner
    }

    /// How much of `keptFree` lies below this place: the covered shares of all its parts, in whole percent. So a mark
    /// counts more than the same area of a large control.
    private func covered(by place: CGRect) -> CGFloat {
        keptFree.reduce(0) { sum, part in
            let common = part.intersection(place)
            return sum + 100 * common.width * common.height / max(part.width * part.height, 1)
        }.rounded()
    }

    // MARK: The status on its card

    /// Puts the status on a card in this place.
    mutating func addStatusCard(_ text: String, at place: OverlayStatusCard.Place) {
        let gap = OverlayStatusCard.gap, display = root.bounds.insetBy(dx: gap, dy: gap)
        let card: CALayer
        switch place {
        case .inside(let corner):
            card = makeStatusCard(text, on: field)
            card.frame = self.place(card.bounds.size, in: corner, margin: Self.statusMargin)
            window.addSublayer(card)
        case .above, .below:
            card = makeStatusCard(text, on: display)
            // The end of the text stays at the right edge of the window.
            let x = min(max(field.maxX - card.bounds.width, display.minX), display.maxX - card.bounds.width)
            let y = place == .above ? field.minY - gap - card.bounds.height : field.maxY + gap
            card.frame.origin = onPixels(CGPoint(x: x, y: y))
            root.addSublayer(card)
        case .left, .right:
            let free = display.divided(
                atDistance: place == .left ? field.minX - gap - display.minX : field.maxX + gap - display.minX,
                from: .minXEdge)
            let side = place == .left ? free.slice : free.remainder
            card = makeStatusCard(text, on: side)
            let x = place == .left ? side.maxX - card.bounds.width : side.minX
            card.frame.origin = onPixels(CGPoint(x: x, y: side.maxY - card.bounds.height))
            root.addSublayer(card)
        }
        statusCard = card
    }

    /// The status of the whole grid, on a plate like those of the labels. It fits into the gap between two rows of
    /// labels, with a bit of space to both.
    private func makeStatusPlate(_ text: String) -> CALayer {
        let padding: CGFloat = 8, spare = OverlayStatusText.spare
        // Whole points, so that the plate and its text begin and end on a pixel.
        let widest = floor(field.width - (labelCell.width - labelSize.width))
        let gap = floor(labelCell.height - labelSize.height)
        let line = status(text).makeLine(
            width: max(40, widest - 2 * padding + spare.width), height: gap - 2 + spare.height)
        let textSize = CGSize(width: line.bounds.width - spare.width, height: line.bounds.height - spare.height)
        let plate = CALayer()
        plate.name = OverlayLayerName.statusCard
        plate.frame.size = CGSize(
            width: textSize.width + 2 * padding,
            height: max(textSize.height, min(textSize.height + 7, gap - 5)))
        plate.cornerRadius = 4
        plate.backgroundColor = theme.plate(.labelPlate).cgColor
        plate.borderColor = theme.color(.outline).cgColor
        plate.borderWidth = theme.isHighContrast ? 1 : 0.5
        // The tails of the letters fill the lower half already. So if a pixel is left over, it goes there too.
        let above = (plate.bounds.height - textSize.height) / 2
        line.frame.origin = CGPoint(x: padding - spare.width, y: (above * scale).rounded(.down) / scale)
        plate.addSublayer(line)
        return plate
    }

    /// The status on an opaque card, where the dark backdrop of the whole grid is not below it.
    private func makeStatusCard(_ text: String, on field: CGRect) -> CALayer {
        status(text).makeCard(width: OverlayStatusCard.widestText(in: field.width))
    }
}

private extension OverlayCorner {
    /// The other corners. The one above or below comes first, because there the text stays on its side.
    var others: [OverlayCorner] {
        switch self {
        case .topLeft: [.bottomLeft, .topRight, .bottomRight]
        case .topRight: [.bottomRight, .topLeft, .bottomLeft]
        case .bottomLeft: [.topLeft, .bottomRight, .topRight]
        case .bottomRight: [.topRight, .bottomLeft, .topLeft]
        }
    }
}
