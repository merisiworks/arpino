import AppKit
import ArpinoCore
import QuartzCore

extension OverlayDrawing {
    /// A label at each control, and the status. The labels leave room for it at its place.
    mutating func addQuickMode(_ quickMode: OverlayQuickModeAnnotation) {
        let labels = quickMode.hints.enumerated().map { index, hint in
            makeHint(hint, name: "\(OverlayLayerName.quickHint).\(index)")
        }
        if quickMode.showsAreas { window.addSublayer(makeAreaLines()) }
        for (hint, label) in zip(quickMode.hints, labels) {
            if let line = makeLineToControl(of: hint, from: label.frame) { window.addSublayer(line) }
        }
        if let control = quickMode.hints.first(where: \.selected)?.control {
            addOutline(around: control.frame, name: OverlayLayerName.quickControl)
        }
        labels.forEach(window.addSublayer)
        let text = frame.visibleStatusText
        if !text.isEmpty { addStatusCard(text, at: quickMode.statusPlace) }
    }

    private func makeHint(_ hint: OverlayQuickHint, name: String) -> CALayer {
        let center = hint.position.position(in: field), isSmall = hint.size == .small
        let size = CGSize(width: hint.size.width(of: hint.text), height: hint.size.height)
        var font = NSFont.systemFont(ofSize: isSmall ? 11 : 15, weight: .bold)
        // Two of the widest letters, such as "WW", must be a bit smaller to fit.
        let share = (size.width - 3) / font.width(of: hint.text)
        if share < 1 { font = .systemFont(ofSize: font.pointSize * share, weight: .bold) }
        let origin = onPixels(CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        let label = makePlate(
            hint.text, name: name, frame: CGRect(origin: origin, size: size), font: font, cornerRadius: isSmall ? 4 : 7,
            foreground: .labels, fill: hint.selected ? .selection : .labelPlate)
        label.borderColor = theme.color(.labels).opaque
            .faded(to: hint.selected || theme.isHighContrast ? 0.9 : 0.5).cgColor
        label.borderWidth = hint.selected ? 2 : 1
        return label
    }

    /// The lines between the areas. They have a dark edge like the marks, because they lie on the window itself.
    private func makeAreaLines() -> CALayer {
        let path = CGMutablePath()
        path.addLines(columns: 4, rows: 4, in: field)
        let lines = makeLine(OverlayLayerName.quickAreas, path: path, color: .foundControl, width: 1)
        addEdge(to: lines)
        return lines
    }

    /// The line from a label that does not lie on its control to the point of the click, where it ends in a dot.
    private func makeLineToControl(of hint: OverlayQuickHint, from label: CGRect) -> CALayer? {
        guard let control = hint.control, !label.intersects(control.frame.frame(in: field)) else { return nil }
        let end = control.point.position(in: field), path = CGMutablePath()
        path.move(to: CGPoint(
            x: min(max(end.x, label.minX), label.maxX), y: min(max(end.y, label.minY), label.maxY)))
        path.addLine(to: end)
        path.addEllipse(in: CGRect(x: end.x - 1.5, y: end.y - 1.5, width: 3, height: 3))
        let line = makeLine(
            OverlayLayerName.quickLine, path: path, color: .foundControl, width: max(theme.lineWidth, 1.5), cap: .round)
        line.fillColor = line.strokeColor
        addEdge(to: line)
        return line
    }
}
