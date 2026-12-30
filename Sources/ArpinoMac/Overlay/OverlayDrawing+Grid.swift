import AppKit
import ArpinoCore
import QuartzCore

extension OverlayDrawing {
    /// The corners of the whole grid. Its border, its backdrop, the glow and the material below all have them.
    static let cornerRadius: CGFloat = 12

    /// Where the grid lies. With an open loupe it reaches far beyond the display.
    var gridField: CGRect { openLoupe?.plan.enlarge(field) ?? field }

    /// The outline and pointer mark live above this pane and stay at full strength.
    var gridStrength: Float { frame.showsFaintSubgrid ? 0.35 : 1 }
    var gridOpacity: Float { Float(theme.gridOpacity) * gridStrength }

    /// The backdrop, the lines, the chosen region and the labels, as far as they are visible.
    mutating func addGrid() {
        guard let visibleGrid else { return }
        grid.masksToBounds = true
        grid.opacity = gridOpacity
        root.insertSublayer(grid, below: window)
        if visibleGrid == field {
            addBackdrop()
            addEdgeGlow()
            grid.addSublayer(makeLine(
                OverlayLayerName.border, path: .rounded(field, radius: Self.cornerRadius),
                color: .border, width: theme.lineWidth))
            if frame.isContinuous { grid.addSublayer(makeContinuousBorder()) }
        } else {
            // The picture of the loupe takes the place of the backdrop.
            if openLoupe == nil { addBackdrop() }
            keptFree.append(visibleGrid)
        }
        grid.addSublayer(makeGridLines())
        if let region = frame.selectedRegion { addSelectedRegion(region) }
        if let region = frame.subgridRegion { grid.addSublayer(makeSubgrid(region)) }
        addLabels()
    }

    /// The motion of the opening bends the band together with the lines.
    private func addEdgeGlow() {
        guard theme.hasEdgeGlow else { return }
        edgeGlow.opacity = Float(OverlayEdgeGlow.restingOpacity * theme.surfaceOpacity)
        edgeGlow.sublayers = OverlayEdgeGlow.makePieces(around: field, scale: scale)
        grid.addSublayer(edgeGlow)
    }

    private func addBackdrop() {
        let backdrop = CALayer(), color = theme.color(.backdrop)
        backdrop.name = OverlayLayerName.backdrop
        backdrop.frame = field
        backdrop.backgroundColor = (theme.isTranslucent ? color : color.opaque).cgColor
        backdrop.opacity = Float(theme.surfaceOpacity)
        backdrop.cornerRadius = Self.cornerRadius
        grid.addSublayer(backdrop)
    }

    // MARK: Lines

    /// The dashes that mark Continuous Grid.
    private func makeContinuousBorder() -> CALayer {
        let width = max(theme.lineWidth, 1)
        let border = makeLine(
            OverlayLayerName.continuousBorder,
            path: CGPath(rect: field.insetBy(dx: width / 2, dy: width / 2), transform: nil),
            color: .border, width: width, cap: .round)
        border.lineDashPattern = [NSNumber(value: max(4, width * 5)), NSNumber(value: max(2, width * 2))]
        return border
    }

    private func makeGridLines() -> CALayer {
        let path = CGMutablePath()
        path.addLines(columns: frame.layout.fieldColumns, rows: frame.layout.fieldRows, in: gridField)
        return makeLine(OverlayLayerName.gridLines, path: path, color: .lines, width: theme.cellLineWidth)
    }

    private func makeSubgrid(_ region: NormalizedGridRect) -> CALayer {
        let place = region.frame(in: gridField), path = CGMutablePath()
        path.addRect(place)
        path.addLines(columns: 4, rows: 4, in: place)
        let subgrid = makeLine(
            OverlayLayerName.subgrid, path: path, color: .smallLines, width: theme.cellLineWidth, cap: .round)
        subgrid.lineDashPattern = [4, 3]
        return subgrid
    }

    // MARK: Chosen region

    private mutating func addSelectedRegion(_ region: NormalizedGridRect) {
        let layer = CALayer()
        layer.name = OverlayLayerName.selectedRegion
        layer.frame = region.frame(in: gridField)
        layer.cornerRadius = min(6, min(layer.bounds.width, layer.bounds.height) / 4)
        // Over the picture of the loupe, a lighter tint leaves the content readable.
        let share = theme.surfaceOpacity * (openLoupe == nil ? 1 : 0.35)
        layer.backgroundColor = theme.color(.selection).faded(to: share).cgColor
        layer.borderColor = theme.color(.border).cgColor
        layer.borderWidth = max(theme.lineWidth * 2, theme.lineWidth + 1)
        if theme.isAnimated, frame.stage != .fullGrid { lightUp(layer) }
        selectedRegion = layer
        grid.addSublayer(layer)
    }

    /// The region appears within 80 milliseconds, and its glow is strongest for a moment.
    private func lightUp(_ region: CALayer) {
        let appearance = CABasicAnimation(keyPath: "opacity")
        appearance.fromValue = 0.55
        appearance.beginTime = start
        appearance.duration = 0.08
        appearance.timingFunction = CAMediaTimingFunction(name: .easeOut)
        region.add(appearance, forKey: "arpino.overlay.selection")

        region.shadowColor = theme.color(.border).cgColor
        region.shadowRadius = max(4, min(8, theme.lineWidth * 3))
        region.shadowOffset = .zero
        region.shadowOpacity = Float(0.16 * theme.surfaceOpacity)
        // A shadow with a path of its own is cheap to draw.
        region.shadowPath = .rounded(region.bounds, radius: region.cornerRadius)
        let pulse = CAKeyframeAnimation(keyPath: "shadowOpacity")
        pulse.values = [0.16, 0.42, 0.16].map { $0 * theme.surfaceOpacity }
        pulse.keyTimes = [0, 0.35, 1]
        pulse.beginTime = start
        pulse.duration = 0.2
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        region.add(pulse, forKey: "arpino.overlay.selectionGlow")
    }

    // MARK: Labels

    private static let labelPadding: CGFloat = 3

    /// The height of the letters in the configured size.
    private var labelTextHeight: CGFloat {
        NSFont.systemFont(ofSize: CGFloat(theme.fontSize), weight: .semibold).boundingRectForFont.height
    }

    /// The size of a cell with a label, if the grid lies in this field.
    func labelCell(in field: CGRect) -> CGSize {
        let region = frame.layout.labelRegion.frame(in: field)
        return CGSize(
            width: region.width / CGFloat(frame.layout.labelColumns),
            height: region.height / CGFloat(frame.layout.labelRows))
    }
    var labelCell: CGSize { labelCell(in: field) }

    /// The size of a label in the middle of its cell. The loupe does not enlarge the labels, so that they cover less.
    var labelSize: CGSize {
        let cell = labelCell
        return CGSize(
            width: labelLength(in: cell.width, preferred: max(42, CGFloat(theme.fontSize) * 2)),
            height: labelLength(in: cell.height, preferred: max(24, ceil(labelTextHeight + Self.labelPadding))))
    }

    /// The preferred length if the cell has room for it and a point on each side. At least 4 points, but never more
    /// than the cell. In whole pixels, so that all edges of a label are sharp.
    private func labelLength(in cell: CGFloat, preferred: CGFloat) -> CGFloat {
        inPixels(min(cell, max(4, min(preferred, max(0, cell - 2)))))
    }

    /// The letters have the configured size if they fit. In a small cell, a capital letter fills most of the height of
    /// its plate. Even a W is not wider than the size of its font.
    private func labelFont(in plate: CGSize) -> NSFont {
        let font = NSFont.systemFont(ofSize: CGFloat(theme.fontSize), weight: .semibold)
        let letters = frame.layout.cells.map(\.label.count).max() ?? 1
        let share = min(1, plate.height * 0.6 / font.capHeight, plate.width / CGFloat(letters) / font.pointSize)
        return NSFont.systemFont(ofSize: font.pointSize * share, weight: .semibold)
    }

    private func addLabels() {
        let region = frame.layout.labelRegion.frame(in: gridField), cell = labelCell(in: gridField)
        let largest = labelSize
        // If the mark lies in a cell, the label of that cell moves to the left. All letters of the row stay equal.
        let besideMark = markIsInACell
            ? min(largest.width, inPixels((cell.width - markSize) / 2 - Self.labelPadding)) : largest.width
        let font = labelFont(in: CGSize(width: besideMark, height: largest.height))
        let fill = theme.plate(.labelPlate).cgColor, outline = theme.color(.outline).cgColor
        let ink = theme.color(.labels).cgColor
        // With Increase Contrast nothing shines through a label. On the small cells it is then only as wide as its
        // letter, so that it does not hide a small control.
        let isAsWideAsItsLetter = theme.isHighContrast && [.cellSelected, .resolved].contains(frame.stage)
        let housing = frame.geometry.cameraHousing(in: root.bounds.size)
        for gridCell in frame.layout.cells {
            var size = largest
            if isAsWideAsItsLetter {
                size.width = min(size.width, ceil(font.width(of: gridCell.label)) + Self.labelPadding)
            }
            var place = CGPoint(
                x: CGFloat(gridCell.column) * cell.width + (cell.width - size.width) / 2 + region.minX,
                y: CGFloat(gridCell.row) * cell.height + (cell.height - size.height) / 2 + region.minY)
            if markIsInACell, gridCell.column * 2 + 1 == frame.layout.labelColumns {
                size.width = besideMark
                place.x = region.midX - markSize / 2 - Self.labelPadding - size.width
            }
            if let housing, housing.intersects(CGRect(origin: place, size: size)) {
                // The label goes below the housing, as far as its cell has room. The small cells of a square have
                // none, and nothing behind the housing can be clicked.
                let lowest = region.minY + CGFloat(gridCell.row + 1) * cell.height - size.height - 1
                place.y = max(place.y, min(housing.maxY + 1, lowest))
            }
            let plate = CALayer()
            plate.name = OverlayLayerName.cellLabel
            plate.frame = CGRect(origin: onPixels(place), size: size)
            plate.cornerRadius = min(4, min(size.width, size.height) / 2)
            plate.backgroundColor = fill
            plate.borderColor = outline
            plate.borderWidth = theme.isHighContrast ? 1 : 0.5
            plate.masksToBounds = true
            plate.addSublayer(makeText(gridCell.label, font: font, color: ink, in: plate.bounds))
            labels.addSublayer(plate)
        }
        grid.addSublayer(labels)
    }
}

extension CGMutablePath {
    /// The lines between the columns and rows of a grid in `field`.
    func addLines(columns: Int, rows: Int, in field: CGRect) {
        for index in 1..<max(columns, rows, 2) {
            if index < columns {
                let x = field.minX + field.width * CGFloat(index) / CGFloat(columns)
                move(to: CGPoint(x: x, y: field.minY))
                addLine(to: CGPoint(x: x, y: field.maxY))
            }
            if index < rows {
                let y = field.minY + field.height * CGFloat(index) / CGFloat(rows)
                move(to: CGPoint(x: field.minX, y: y))
                addLine(to: CGPoint(x: field.maxX, y: y))
            }
        }
    }
}
