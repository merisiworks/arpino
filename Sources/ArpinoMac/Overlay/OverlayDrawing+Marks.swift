import AppKit
import ArpinoCore
import QuartzCore

extension OverlayDrawing {
    /// The control that target guidance chose. Only an outline, so that the labels below it stay readable.
    mutating func addGuidance() {
        guard let control = frame.guidance?.proposedControl else { return }
        keptFree.append(addOutline(around: control, name: OverlayLayerName.guidanceHalo))
    }

    /// An outline with a bit of space around a control. Returns the place that it takes.
    @discardableResult
    func addOutline(around control: NormalizedGridRect, name: String) -> CGRect {
        let width = max(theme.lineWidth, 2), space = width + 2
        let control = control.frame(in: field), shown = seen(control)
        let place = shown.insetBy(dx: -space, dy: -space)
        let outline = makeLine(
            name, path: .rounded(place.insetBy(dx: width / 2, dy: width / 2), radius: 4),
            color: .foundControl, width: width)
        addEdge(to: outline)
        if let plan = openLoupe?.plan, shown != control {
            growWithLoupe(outline, "transform", from: plan.shrinking(outline.position))
        }
        window.addSublayer(outline)
        return place
    }

    /// The mark at the place where the click would land: a crosshair, or the symbol of any other action. Nudge adds
    /// long arms around it.
    mutating func addReticle() {
        guard let point = frame.gridRepeat?.target ?? frame.guidance?.proposedPoint ?? frame.reticle else { return }
        let place = point.position(in: field)
        let target = onPixels(seen(CGRect(origin: place, size: .zero)).origin)
        keptFree.append(surroundings(of: target))
        let symbol = actionSymbol
        if frame.nudge != nil {
            window.addSublayer(makeNudgeCrosshair(at: target, color: symbol?.color ?? .border))
        }
        let reticle = symbol.map {
            makeSymbolMark($0.text, name: OverlayLayerName.reticle, at: target, color: $0.color)
        } ?? makeCrosshair(at: target)
        growWithLoupe(reticle, "position", from: place)
        window.addSublayer(reticle)
    }

    /// The symbol and color of the frame's action. A plain click has none.
    private var actionSymbol: (text: String, color: OverlayColor)? {
        switch frame.action {
        case .move: ("M", .moveMark)
        case .click(.primary, _): nil
        case .click(let button, _): (button.symbol, .otherButtonMark)
        }
    }

    /// Marks where Free Mode opened or where its button went down, and shows what the held keys do.
    mutating func addFreeMode() {
        guard let freeMode = frame.freeMode else { return }
        // No frame follows the pointer. But each key brings one, also when it comes up and ends a movement.
        if let pointer { keptFree.append(surroundings(of: pointer)) }
        guard let origin = freeMode.origin else { return }
        let place = onPixels(origin.position(in: field))
        keptFree.append(surroundings(of: place))
        let (text, color): (String, OverlayColor) = switch (freeMode.keys.heldButton, freeMode.keys.direction) {
        case (nil, nil): ("•", .clickMark)
        case (nil, let direction?): (direction.arrow, .moveMark)
        case (let button?, nil): (button.symbol, .otherButtonMark)
        case (_?, _?): ("◇", .dragMark)
        }
        window.addSublayer(makeSymbolMark(text, name: OverlayLayerName.freeModeMark, at: place, color: color))
        if freeMode.keys.heldButton != nil, freeMode.keys.direction != nil {
            window.addSublayer(makeDragOrigin(at: place))
        }
    }

    // MARK: Shapes

    /// True if the middle of the chosen row lies in a cell, and not on the line between two.
    var markIsInACell: Bool { frame.stage == .rowSelected && !frame.layout.labelColumns.isMultiple(of: 2) }

    /// After a choice, a mark is only so large that the letters around it stay readable. Its edges lie on pixels.
    var markSize: CGFloat {
        let cell = labelCell(in: gridField)
        let largest: CGFloat = switch frame.stage {
        case .fullGrid, .resolved: theme.markSize
        case .rowSelected: cell.width * (markIsInACell ? 1 : 2) / 3
        case .cellSelected: cell.width * 0.72
        }
        return min(theme.markSize, inPixels(largest / 2) * 2)
    }

    /// Thicker lines would leave nothing of the ring.
    private var markLineWidth: CGFloat { min(theme.markLineWidth, markSize / 4) }

    /// A mark counts from its target: the point (0, 0) of its path lies there.
    private func makeMark(
        _ name: String, path: CGPath, size: CGFloat, at target: CGPoint, color: OverlayColor, width: CGFloat,
        cap: CAShapeLayerLineCap = .round
    ) -> CAShapeLayer {
        let mark = makeLine(name, path: path, color: color, width: width, cap: cap)
        mark.bounds = square(size, around: .zero)
        mark.position = target
        addEdge(to: mark)
        return mark
    }

    /// Marks lie directly on the windows below. A dark edge keeps them visible on a light window. A shadow without blur
    /// draws it, so that the edge moves with its mark.
    func addEdge(to mark: CAShapeLayer) {
        mark.shadowPath = mark.path?.copy(
            strokingWithWidth: mark.lineWidth + 2, lineCap: .round, lineJoin: .round, miterLimit: 10)
        mark.shadowColor = theme.color(.outline).cgColor
        mark.shadowRadius = 0
        mark.shadowOffset = .zero
        mark.shadowOpacity = 1
    }

    private func square(_ size: CGFloat, around center: CGPoint) -> CGRect {
        CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
    }

    /// How far the arms of a nudge reach from the target.
    private var nudgeRadius: CGFloat { max(theme.markSize, 16) }

    /// What must stay visible around a mark or the pointer. The arms of a nudge fit into it, so nothing makes room when
    /// they appear.
    private func surroundings(of mark: CGPoint) -> CGRect { square(nudgeRadius * 3, around: mark) }

    private func makeCrosshair(at target: CGPoint) -> CALayer {
        let size = markSize, width = markLineWidth, path = CGMutablePath()
        path.addEllipse(in: square(size, around: .zero).insetBy(dx: width, dy: width))
        path.addCross(from: 0, to: size / 2)
        return makeMark(
            OverlayLayerName.reticle, path: path, size: size, at: target, color: .clickMark, width: width)
    }

    /// Four arms with a gap in the middle, so that the target itself stays visible.
    private func makeNudgeCrosshair(at target: CGPoint, color: OverlayColor) -> CALayer {
        let path = CGMutablePath()
        path.addCross(from: max(markLineWidth * 2, 3), to: nudgeRadius)
        return makeMark(
            OverlayLayerName.nudgeCrosshair, path: path, size: nudgeRadius * 2, at: target, color: color,
            width: max(theme.lineWidth, 1))
    }

    /// A symbol on a dark disc with a colored ring.
    private func makeSymbolMark(_ symbol: String, name: String, at target: CGPoint, color: OverlayColor) -> CALayer {
        let size = markSize, width = markLineWidth, disc = square(size, around: .zero)
        let ring = makeMark(
            name, path: CGPath(ellipseIn: disc.insetBy(dx: width / 2, dy: width / 2), transform: nil), size: size,
            at: target, color: color, width: width, cap: .butt)
        ring.fillColor = theme.plate(.labelPlate).cgColor

        let text = CATextLayer()
        text.name = name + ".symbol"
        text.string = symbol
        text.alignmentMode = .center
        text.foregroundColor = theme.color(.labels).cgColor
        let font = NSFont.monospacedSystemFont(ofSize: size * 0.55, weight: .bold)
        text.font = font
        text.fontSize = font.pointSize
        // The layer draws the baseline one ascender below its top. Move it so that the glyph itself is in the middle.
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: symbol, attributes: [.font: font]))
        let glyph = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let place = CGPoint(x: disc.minX, y: glyph.midY - font.ascender)
        text.frame = CGRect(origin: onPixels(place, in: target), size: disc.size)
        text.contentsScale = scale
        ring.addSublayer(text)
        return ring
    }

    /// An open ring with a line out of it: the place where the drag took hold.
    private func makeDragOrigin(at target: CGPoint) -> CALayer {
        let size: CGFloat = 28, radius = size * 0.24, width = max(theme.lineWidth, 1.5)
        let openLink = CGMutablePath(), tether = CGMutablePath()
        openLink.addArc(center: .zero, radius: radius, startAngle: .pi * 0.15, endAngle: .pi * 1.85, clockwise: false)
        tether.move(to: CGPoint(x: radius * 0.75, y: -radius * 0.75))
        tether.addLine(to: CGPoint(x: size / 2 - width, y: width - size / 2))
        let origin = CALayer()
        origin.name = OverlayLayerName.freeModeDragOrigin
        for (part, path) in [("openLink", openLink), ("tether", tether)] {
            origin.addSublayer(makeMark(
                "\(OverlayLayerName.freeModeDragOrigin).\(part)", path: path, size: size, at: target,
                color: .border, width: width))
        }
        return origin
    }
}

private extension CGMutablePath {
    /// Four lines that go away from the middle, between these two distances.
    func addCross(from start: CGFloat, to end: CGFloat) {
        for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] {
            move(to: CGPoint(x: x * start, y: y * start))
            addLine(to: CGPoint(x: x * end, y: y * end))
        }
    }
}

private extension PointerButton {
    var symbol: String {
        switch self {
        case .primary: "1"
        case .secondary: "2"
        case .middle: "3"
        case .back: "‹"
        case .forward: "›"
        }
    }
}

private extension FreeModeVector {
    var arrow: String {
        switch self {
        case .up: "↑"
        case .down: "↓"
        case .left: "←"
        case .right: "→"
        case .upLeft: "↖"
        case .upRight: "↗"
        case .downLeft: "↙"
        case .downRight: "↘"
        }
    }
}
