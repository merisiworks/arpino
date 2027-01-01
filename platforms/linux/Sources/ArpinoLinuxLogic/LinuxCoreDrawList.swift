import ArpinoCore
import ArpinoWindowsLogic
import Foundation

/// Same normalized grid, label placement, status fragments and theme as on
/// macOS. Convert to pixels once, at the selected monitor's scale.
public struct LinuxCoreDrawList {
    private typealias Rect = WindowsDrawRect
    private typealias Point = WindowsDrawPoint
    private typealias Color = WindowsDrawColor
    private let frame: OverlayFrame
    private let field: Rect
    private let screen: Rect
    private let scale: Double
    private var reserved: [Rect] = []
    private var list: [WindowsDrawCommand] = []
    private var expansion: WindowsGridExpansion?
    private static let glowColors = ["#5B8CFF", "#A06BFF", "#FF6FB1", "#FFB547"].compactMap(Color.init(hex:))
    private var theme: VisualTheme { frame.theme }

    public static func commands(for frame: OverlayFrame, opening: Bool = false,
                                loupe: LinuxLoupePlan? = nil) -> [WindowsDrawCommand] {
        guard frame.quickMode?.mayBeShown != false else { return [] }
        var drawing = LinuxCoreDrawList(frame)
        drawing.draw(opening: opening, loupe: loupe)
        return drawing.list
    }

    /// Wayland takes the blur region in surface coordinates. The grid is
    /// drawn in pixels using Core's rounded DPI. Map both edges of that same
    /// rectangle to the surface, including the fractional buffer rounding.
    package static func blurRegion(for frame: OverlayFrame, on entry: LinuxDisplayLayout.Entry)
        -> (x: Int32, y: Int32, width: Int32, height: Int32)? {
        guard frame.theme.isTranslucent, let visible = frame.visiblePart, !frame.showsFaintSubgrid else { return nil }
        let rect = LinuxCoreDrawList(frame).rect(visible)
        func edge(_ pixel: Double, _ length: Int32, _ direction: FloatingPointRoundingRule) -> Int32 {
            let buffer = (Double(length) * entry.scale).rounded()
            let surface = (pixel * Double(length) / buffer).rounded(direction)
            return Int32(min(Double(length), max(0, surface)))
        }
        let w = entry.output.logicalWidth, h = entry.output.logicalHeight
        // A partly covered surface coordinate still needs the effect.
        let x = edge(rect.x, w, .down), y = edge(rect.y, h, .down)
        return (x, y, edge(rect.maxX, w, .up) - x, edge(rect.maxY, h, .up) - y)
    }

    private init(_ frame: OverlayFrame) {
        self.frame = frame
        let display = frame.geometry.display, target = frame.geometry.targetFrame, s = display.scaleFactor
        scale = s
        screen = Rect(x: 0, y: 0, width: display.frame.width * s, height: display.frame.height * s)
        field = Rect(x: (target.x - display.frame.x) * s, y: (target.y - display.frame.y) * s,
                     width: target.width * s, height: target.height * s)
    }

    private func rect(_ part: NormalizedGridRect) -> Rect {
        Rect(x: field.x + part.x * field.width, y: field.y + part.y * field.height,
             width: part.width * field.width, height: part.height * field.height)
    }

    private func point(_ mark: NormalizedGridPoint) -> Point {
        Point(x: field.x + mark.x * field.width, y: field.y + mark.y * field.height)
    }

    private func ink(_ part: OverlayColor, _ opacity: Double = 1, plate: Bool = false) -> Color {
        let c = plate ? theme.plate(part) : theme.color(part)
        return Color(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha * opacity)
    }

    private mutating func draw(opening: Bool, loupe: LinuxLoupePlan?) {
        if let quick = frame.quickMode {
            draw(quick)
        } else {
            if let loupe {
                enlargedGrid(loupe)
            } else if let region = frame.visiblePart { grid(in: rect(region)) }
            if let control = frame.guidance?.proposedControl { outline(rect(control)) }
            if let free = frame.freeMode, let origin = free.origin { freeMark(free, at: point(origin)) }
            if let target = frame.gridRepeat?.target ?? frame.guidance?.proposedPoint ?? frame.reticle {
                mark(at: point(target))
            }
        }
        status()
        if let badge = frame.badge { drawBadge(badge) }
        if opening && theme.isAnimated, let expansion {
            list.append(.gridOpening(field: field, columns: frame.layout.fieldColumns, rows: frame.layout.fieldRows,
                                     style: .current, milliseconds: 600, startScale: 0.035, expansion: expansion))
        }
    }

    private mutating func grid(in visible: Rect) {
        let layout = frame.layout
        let opacity = theme.gridOpacity * (frame.showsFaintSubgrid ? 0.35 : 1)
        let lineWidth = max(1, theme.lineWidth * scale), radius = visible == field ? 12 * scale : 5 * scale
        list.append(.fillRoundedRect(rect: visible, radius: radius, color: ink(.backdrop, opacity * theme.surfaceOpacity)))
        if visible == field && theme.hasEdgeGlow {
            let depth = min(16 * scale, min(field.width, field.height) / 4)
            list.append(.edgeGlow(rect: field, radius: radius, depth: depth, opacity: 0.72 * theme.surfaceOpacity * opacity,
                                  colors: Self.glowColors))
        }
        let firstLine = list.count
        list.append(.strokeRoundedRect(rect: visible, radius: radius, width: lineWidth, color: ink(.border, opacity)))
        if frame.isContinuous && visible == field {
            list.append(.strokeRoundedRect(rect: field.outset(-4 * scale), radius: 9 * scale, width: lineWidth,
                                           color: ink(.border, opacity)))
        }
        if visible == field {
            lines(in: field, columns: layout.fieldColumns, rows: layout.fieldRows, color: ink(.lines, opacity))
        } else if frame.stage == .rowSelected {
            lines(in: visible, columns: layout.fieldColumns, rows: 1, color: ink(.lines, opacity))
        }
        if let selected = frame.selectedRegion {
            let box = rect(selected)
            let corner = min(6 * scale, min(box.width, box.height) / 4)
            if theme.isAnimated && frame.stage != .fullGrid {
                list.append(.selectionFeedback(.init(
                    rect: box, clip: field, radius: corner, blur: min(8, max(4, theme.lineWidth * 3)) * scale,
                    color: ink(.border, opacity), restingOpacity: 0.16 * theme.surfaceOpacity,
                    peakOpacity: 0.42 * theme.surfaceOpacity, transitionMilliseconds: 80, pulseMilliseconds: 200)))
            }
            list.append(.fillRoundedRect(rect: box, radius: corner,
                                         color: ink(.selection, opacity * theme.surfaceOpacity)))
            list.append(.strokeRoundedRect(rect: box, radius: corner, width: max(2 * lineWidth, lineWidth + scale),
                                           color: ink(.border, opacity)))
        }
        if let subgrid = frame.subgridRegion {
            lines(in: rect(subgrid), columns: 4, rows: 4, color: ink(.smallLines, opacity), dashed: true)
        }
        let firstLabel = list.count
        labels(in: rect(layout.labelRegion), whole: visible == field, opacity: opacity)
        if visible == field && frame.stage == .fullGrid && frame.selectedRegion == nil && frame.subgridRegion == nil {
            // BentSurface uses 17 samples of 0.3629 * sin(pi * t). The
            // native renderer accepts the peak sampled depth, at t = 15/32.
            expansion = WindowsGridExpansion(lines: firstLine..<firstLabel, labels: firstLabel..<list.count,
                                            depthFraction: 0.3629 * sin(.pi * 15 / 32), perspectiveFraction: 1,
                                            peakGlowOpacity: theme.hasEdgeGlow ? theme.surfaceOpacity * opacity : 0)
        }
    }

    private mutating func enlargedGrid(_ plan: LinuxLoupePlan) {
        let source = plan.source, enlarged = plan.destination
        let thickness = max(1, theme.lineWidth * scale)
        let down = enlarged.y > source.maxY
        let x = source.x + source.width / 2
        let from = Point(x: x, y: down ? source.maxY : source.y)
        let to = Point(x: x, y: down ? enlarged.y : enlarged.maxY)
        list.append(.strokeLine(from: from, to: to, width: thickness, color: ink(.border), dashPattern: []))
        list.append(.strokeRoundedRect(rect: source.outset(thickness), radius: 3 * scale,
                                       width: thickness, color: ink(.border)))
        list.append(.strokeRoundedRect(rect: enlarged, radius: 2 * scale, width: thickness, color: ink(.border)))
        lines(in: enlarged, columns: 4, rows: 4, color: ink(.smallLines, theme.gridOpacity), dashed: true)
        labels(in: enlarged, whole: false, opacity: theme.gridOpacity)
        reserved += [source, enlarged]
    }

    private func plateLength(_ cell: Double, preferred: Double) -> Double {
        min(cell, max(4 * scale, min(preferred * scale, cell - 2 * scale)).rounded())
    }

    private func plateHeight(_ cell: Double, whole: Bool) -> Double {
        let height = plateLength(cell, preferred: max(24, ceil(theme.fontSize * 1.2 + 3)))
        // Keep a lane for the on-screen hint even at 800 × 480.
        return whole ? min(height, max(1, (cell * 0.56).rounded())) : height
    }

    private mutating func labels(in region: Rect, whole: Bool, opacity: Double) {
        let layout = frame.layout
        guard layout.labelRows > 0, layout.labelColumns > 0 else { return }
        let width = region.width / Double(layout.labelColumns), height = region.height / Double(layout.labelRows)
        let plateWidth = plateLength(width, preferred: max(42, theme.fontSize * 2))
        let plateHeight = plateHeight(height, whole: whole)
        let besideMark = frame.stage == .rowSelected && !layout.labelColumns.isMultiple(of: 2)
        let available = besideMark ? min(plateWidth, max(1, ((width - markSize) / 2 - 3 * scale).rounded())) : plateWidth
        let letters = Double(max(1, layout.cells.map(\.label.count).max() ?? 1))
        let size = min(theme.fontSize * scale, plateHeight * 0.77, available / letters)
        let compact = theme.isHighContrast && (frame.stage == .cellSelected || frame.stage == .resolved)
        let border = (theme.isHighContrast ? 1 : 0.5) * scale
        let fill = ink(.labelPlate, opacity, plate: true), stroke = ink(.outline, opacity), color = ink(.labels, opacity)
        for cell in layout.cells {
            let atMark = besideMark && cell.column * 2 + 1 == layout.labelColumns
            var w = compact ? min(plateWidth, ceil(size * Double(cell.label.count)) + 3 * scale) : plateWidth
            if atMark { w = available }
            let x = atMark ? region.x + (region.width - markSize) / 2 - 3 * scale - w
                : region.x + Double(cell.column) * width + (width - w) / 2
            let y = region.y + Double(cell.row) * height + (height - plateHeight) / 2
            let box = Rect(x: x.rounded(), y: y.rounded(), width: w, height: plateHeight)
            let corner = min(4 * scale, min(w, plateHeight) / 2)
            // The opening renderer caches these three commands as one
            // small image, keeping the glyph and its plate together.
            list.append(.fillRoundedRect(rect: box, radius: corner, color: fill))
            list.append(.strokeRoundedRect(rect: box, radius: corner, width: border, color: stroke))
            label(cell.label, in: box, size: size, color: color, weight: 600)
        }
    }

    private mutating func lines(in box: Rect, columns: Int, rows: Int, color: Color, dashed: Bool = false) {
        let width = max(1, theme.cellLineWidth * scale), dash = dashed ? [4 * scale, 3 * scale] : []
        for column in 1..<max(columns, 1) {
            let x = box.x + Double(column) * box.width / Double(columns)
            list.append(.strokeLine(from: .init(x: x, y: box.y), to: .init(x: x, y: box.maxY),
                                    width: width, color: color, dashPattern: dash))
        }
        for row in 1..<max(rows, 1) {
            let y = box.y + Double(row) * box.height / Double(rows)
            list.append(.strokeLine(from: .init(x: box.x, y: y), to: .init(x: box.maxX, y: y),
                                    width: width, color: color, dashPattern: dash))
        }
    }

    private mutating func label(_ text: String, in box: Rect, size: Double, color: Color,
                                background: Color? = nil, weight: Int = 700, wraps: Bool = false) {
        guard !text.isEmpty, size > 0, box.width > 0, box.height > 0 else { return }
        list.append(.text(.init(string: text, fontRole: .systemCompact, sizePixels: size, weight: weight, box: box,
                                horizontalAlignment: .center, verticalAlignment: .center, color: color,
                                wraps: wraps, minimumSizePixels: min(9 * scale, size), backingColor: background)))
    }

    private func marker(_ center: Point, diameter: Double) -> Rect {
        Rect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    }

    private mutating func outline(_ box: Rect) {
        reserved.append(box.outset(4 * scale))
        list.append(.strokeRoundedRect(rect: box.outset(2 * scale), radius: 6 * scale,
                                       width: 4 * scale, color: ink(.outline)))
        list.append(.strokeRoundedRect(rect: box.outset(scale), radius: 5 * scale,
                                       width: 2 * scale, color: ink(.foundControl)))
    }

    private var markSize: Double {
        let width = rect(frame.layout.labelRegion).width / Double(max(1, frame.layout.labelColumns))
        let standard = theme.markSize * scale
        switch frame.stage {
        case .fullGrid, .resolved: return standard
        case .rowSelected: return min(standard, width * (frame.layout.labelColumns.isMultiple(of: 2) ? 2 : 1) / 3)
        case .cellSelected: return min(standard, width * 0.72)
        }
    }

    private mutating func mark(at center: Point) {
        let size = markSize
        let stroke = min(size / 4, theme.markLineWidth * scale)
        let symbol: String?, color: OverlayColor
        switch frame.gridRepeat?.action ?? frame.action {
        case .move: symbol = "M"; color = .moveMark
        case .click(let button, _):
            symbol = button == .primary ? nil : button.symbol
            color = button == .primary ? .clickMark : .otherButtonMark
        }
        reserved.append(marker(center, diameter: max(36 * scale, size * 2)))
        if frame.nudge != nil {
            cross(center, from: size * 0.7, to: size * 1.35, stroke: stroke,
                  part: symbol == nil ? .border : color)
        }
        if let symbol { symbolMark(symbol, at: center, color: color); return }
        let box = marker(center, diameter: max(1, size - stroke * 2))
        list.append(.strokeRoundedRect(rect: box, radius: size, width: stroke + 2 * scale, color: ink(.outline)))
        list.append(.strokeRoundedRect(rect: box, radius: size, width: stroke, color: ink(color)))
        cross(center, from: 0, to: size / 2, stroke: stroke, part: color)
    }

    private mutating func cross(_ center: Point, from inner: Double, to outer: Double,
                                stroke: Double, part: OverlayColor) {
        for (width, color) in [(stroke + 1.5 * scale, ink(.outline)), (stroke, ink(part))] {
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                list.append(.strokeLine(from: .init(x: center.x + inner * dx, y: center.y + inner * dy),
                                        to: .init(x: center.x + outer * dx, y: center.y + outer * dy),
                                        width: width, color: color, dashPattern: []))
            }
        }
    }

    private mutating func symbolMark(_ symbol: String, at center: Point, color: OverlayColor) {
        let size = max(markSize, 12 * scale)
        let box = marker(center, diameter: size)
        list.append(.fillRoundedRect(rect: box, radius: size / 2, color: ink(.labelPlate, plate: true)))
        list.append(.strokeRoundedRect(rect: box.outset(scale), radius: size, width: 3 * scale, color: ink(.outline)))
        list.append(.strokeRoundedRect(rect: box, radius: size / 2, width: min(theme.markLineWidth * scale, size / 4),
                                       color: ink(color)))
        label(symbol, in: box, size: size * 0.72, color: ink(.labels))
    }

    private mutating func freeMark(_ free: OverlayFreeMode, at origin: Point) {
        reserved.append(marker(origin, diameter: max(36 * scale, markSize * 2)))
        switch (free.keys.heldButton, free.keys.direction) {
        case (nil, nil): symbolMark("•", at: origin, color: .clickMark)
        case (nil, let direction?): symbolMark(direction.arrow, at: origin, color: .moveMark)
        case (let button?, nil): symbolMark(button.symbol, at: origin, color: .otherButtonMark)
        case (_?, _?):
            list.append(.pendingDragOrigin(rect: marker(origin, diameter: markSize * 1.75),
                                           width: 2 * scale, color: ink(.dragMark)))
            symbolMark("◇", at: origin, color: .dragMark)
        }
    }

    private mutating func draw(_ quick: OverlayQuickModeAnnotation) {
        if quick.showsAreas { lines(in: field, columns: 4, rows: 4, color: ink(.foundControl)) }
        var plates: [(OverlayQuickHint, Rect)] = []
        for hint in quick.hints {
            let p = point(hint.position), width = hint.size.width(of: hint.text) * scale, height = hint.size.height * scale
            let box = Rect(x: p.x - width / 2, y: p.y - height / 2, width: width, height: height)
            plates.append((hint, box))
            if let control = hint.control, !box.intersects(rect(control.frame)) {
                let target = point(control.point)
                for (width, color) in [(3 * scale, ink(.outline)), (scale, ink(.foundControl))] {
                    list.append(.strokeLine(from: p, to: target, width: width, color: color, dashPattern: []))
                    list.append(.fillRoundedRect(rect: marker(target, diameter: width + 3 * scale), radius: 4 * scale,
                                                 color: color))
                }
            }
        }
        if let control = quick.hints.first(where: \.selected)?.control { outline(rect(control.frame)) }
        for (hint, box) in plates {
            reserved.append(box.outset(2 * scale))
            let small = hint.size == .small, radius = (small ? 4 : 7) * scale
            let fill: OverlayColor = hint.selected ? .selection : .labelPlate
            list.append(.fillRoundedRect(rect: box, radius: radius, color: ink(fill, plate: true)))
            list.append(.strokeRoundedRect(rect: box, radius: radius, width: (hint.selected ? 2 : 1) * scale,
                                          color: ink(.labels, hint.selected || theme.isHighContrast ? 0.9 : 0.5)))
            let size = min((small ? 11 : 15) * scale, (box.width - 3 * scale) / Double(max(1, hint.text.count)))
            label(hint.text, in: box, size: max(1, size), color: ink(.labels))
        }
    }

    private mutating func status() {
        let text = statusText()
        guard !text.isEmpty else { return }
        let size = min(max(11, theme.fontSize), 28) * scale
        let place = frame.quickMode?.statusPlace ??
            OverlayStatusCard.usualPlace(for: frame.geometry, fontSize: size / scale)
        if case .inside = place, frame.visiblePart == .full {
            gridStatus(text, preferred: size)
            return
        }
        let gap = OverlayStatusCard.gap * scale, inset = OverlayStatusCard.padding * scale
        let room: Double
        switch place {
        case .left: room = field.x - gap * 2
        case .right: room = screen.width - field.maxX - gap * 2
        case .above, .below: room = screen.width - 2 * gap
        case .inside: room = field.width - 2 * OverlayStatusCard.margin.x * scale
        }
        let available = min(screen.width - 2 * gap, max(1, room))
        let limit = OverlayStatusCard.widestText(in: available / scale) * scale
        let estimate = Double(text.count) * size * 0.65
        let width = min(available, max(128 * scale, min(estimate, limit) + inset))
        let lines = min(6, max(1, ceil(estimate / max(1, width - inset))))
        let height = min(screen.height - 2 * gap, lines * 1.28 * size + inset)
        var x = field.x + (field.width - width) / 2, y = field.y + (field.height - height) / 2
        switch place {
        case .above: y = field.y - height - gap
        case .below: y = field.maxY + gap
        case .left: x = field.x - width - gap
        case .right: x = field.maxX + gap
        case .inside(let corner):
            let preferred = frame.freeMode != nil ? OverlayCorner.topRight : corner
            let box = cornerBox(width: width, height: height, preferred: preferred)
            x = box.x
            y = box.y
        }
        let box = Rect(x: max(gap, min(x, screen.width - width - gap)),
                       y: max(gap, min(y, screen.height - height - gap)), width: width, height: height)
        reserved.append(box)
        list.append(.fillRoundedRect(rect: box, radius: 8 * scale, color: ink(.labelPlate, plate: true)))
        list.append(.strokeRoundedRect(rect: box, radius: 8 * scale, width: scale, color: ink(.border, 0.55)))
        label(text, in: box.outset(-6 * scale), size: size, color: ink(.labels), weight: 600, wraps: true)
    }

    /// On the whole grid the hint straddles a row boundary. Keep the
    /// keyboard labels clear even on low-resolution and portrait displays.
    private mutating func gridStatus(_ text: String, preferred: Double) {
        let cellHeight = field.height / Double(max(1, frame.layout.fieldRows))
        let cellWidth = field.width / Double(max(1, frame.layout.fieldColumns))
        let gap = max(1, cellHeight - plateHeight(cellHeight, whole: true) - 2 * scale)
        let labelWidth = plateLength(cellWidth, preferred: max(42, theme.fontSize * 2))
        let margin = max(2 * scale, (cellWidth - labelWidth) / 2)
        let widest = max(1, field.width - margin * 2)
        let length = Double(max(1, text.count)) * 0.64
        let size = max(1, min(preferred, gap * 0.77, (widest - 16 * scale) / length))
        let height = min(gap, size * 1.25 + 6 * scale)
        let width = min(widest, size * length + 16 * scale)
        let box = Rect(x: field.maxX - margin - width, y: field.maxY - cellHeight - height / 2,
                       width: width, height: height)
        reserved.append(box)
        list.append(.fillRoundedRect(rect: box, radius: 4 * scale, color: ink(.labelPlate, plate: true)))
        list.append(.strokeRoundedRect(rect: box, radius: 4 * scale, width: scale, color: ink(.outline)))
        label(text, in: box, size: size, color: ink(.status), weight: 600)
    }

    private func cornerBox(width: Double, height: Double, preferred: OverlayCorner) -> Rect {
        let x = OverlayStatusCard.margin.x * scale, y = OverlayStatusCard.margin.y * scale
        let boxes = ([preferred] + OverlayCorner.allCases.filter { $0 != preferred }).map { corner in
            Rect(x: corner.isLeft ? field.x + x : field.maxX - width - x,
                 y: corner.isTop ? field.y + y : field.maxY - height - y, width: width, height: height)
        }
        return boxes.first { candidate in
            !reserved.contains(where: candidate.intersects)
        } ?? boxes[0]
    }

    private mutating func drawBadge(_ text: String) {
        let size = 13 * scale
        let width = min(field.width, max(64 * scale, Double(text.count) * size * 0.75 + 16 * scale))
        let box = cornerBox(width: width, height: 26 * scale, preferred: .topLeft)
        list.append(.fillRoundedRect(rect: box, radius: 7 * scale, color: ink(.border)))
        label(text, in: box, size: size, color: ink(.outline))
    }

    private func statusText() -> String {
        guard frame.quickMode != nil else { return Self.linuxWords(frame.visibleStatusText) }
        // A Quick Mode query can itself contain "Return" or "Delete".
        // Translate hints and key prefixes separately from the user's text.
        return frame.statusFragments.compactMap { fragment -> String? in
            let text = [fragment].statusText(showingHints: theme.showsOnScreenHints, compact: true)
            guard !text.isEmpty else { return nil }
            if fragment.kind == .instruction { return Self.linuxWords(text) }
            if text.hasSuffix(fragment.text), text != fragment.text {
                return Self.linuxWords(String(text.dropLast(fragment.text.count))) + fragment.text
            }
            return text
        }.joined(separator: " · ")
    }

    static func linuxWords(_ text: String) -> String {
        text.replacingOccurrences(of: "Right Option", with: "Right Alt")
            .replacingOccurrences(of: "Right Command", with: "Right Super")
            .replacingOccurrences(of: "Right Control", with: "Right Ctrl")
            .replacingOccurrences(of: "⌘", with: "Super+")
            .replacingOccurrences(of: "⌃", with: "Ctrl+")
            .replacingOccurrences(of: "⌥", with: "Alt+")
            .replacingOccurrences(of: "⇧", with: "Shift+")
            .replacingOccurrences(of: "Return", with: "Enter")
            .replacingOccurrences(of: "Delete", with: "Backspace")
    }
}

private extension WindowsDrawRect {
    func outset(_ amount: Double) -> Self {
        .init(x: x - amount, y: y - amount, width: width + 2 * amount, height: height + 2 * amount)
    }

    func intersects(_ other: Self) -> Bool {
        maxX > other.x && maxY > other.y && x < other.maxX && y < other.maxY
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
