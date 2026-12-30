import AppKit
import ArpinoCore
import QuartzCore

/// One frame of the overlay as a tree of layers. `OverlayLayerName` shows the tree.
///
/// All places are points of the display, with the origin at its top left. The layers that carry others count in the
/// same way (`makeSheet`), so no place ever has to be converted.
@MainActor
struct OverlayDrawing {
    /// What the loupe adds to a drawing. `OverlayLoupe` decides about it.
    struct Loupe {
        let plan: OverlayLoupePlan
        /// Nil until there is one. The drawing looks as usual then, but the status already makes room.
        var picture: CGImage?
        /// When the first picture came. The loupe grows from then on.
        var openedAt: CFTimeInterval = 0
    }

    let frame: OverlayFrame
    /// Pixels for each point.
    let scale: CGFloat
    /// When the first frame with this choice came. The chosen row or square lights up then.
    let start: CFTimeInterval
    let loupe: Loupe?
    /// Where the pointer is. Only Free Mode needs it: the marks of the other modes show what the person aims at.
    let pointer: CGPoint?
    /// The window or the display that the frame covers. The positions of a frame are fractions of it.
    let field: CGRect
    /// The part of the grid that is visible. Nil without a grid.
    let visibleGrid: CGRect?

    let root = CALayer()
    /// Carries the grid with its backdrop, and cuts off what a choice has hidden.
    let grid: CALayer
    /// Carries all that lies over the grid, and cuts off what lies outside `field`.
    let window: CALayer
    let edgeGlow: CALayer
    let labels: CALayer
    var selectedRegion: CALayer?
    /// What carries the status, inside the window or beside it.
    var statusCard: CALayer?

    /// What the person aims with: the chosen part of the grid with its letters, the marks, the outline of a control and
    /// the loupe. The status and the badge get their places last, where they cover the least of it.
    var keptFree: [CGRect] = []
    /// Where the status and the badge lie, from one drawing to the next.
    var corners: OverlayCorners

    var theme: VisualTheme { frame.theme }

    init(
        of frame: OverlayFrame, size: CGSize, scale: CGFloat, start: CFTimeInterval = CACurrentMediaTime(),
        corners: OverlayCorners = OverlayCorners(), loupe: Loupe? = nil, pointer: CGPoint? = nil
    ) {
        self.frame = frame
        self.scale = scale
        self.start = start
        self.corners = corners.kept(for: frame)
        self.loupe = loupe
        self.pointer = pointer
        field = frame.geometry.field(in: size)
        visibleGrid = frame.visiblePart?.frame(in: field)
        window = Self.makeSheet(OverlayLayerName.window, over: field)
        labels = Self.makeSheet(OverlayLayerName.labels, over: field)
        edgeGlow = Self.makeSheet(OverlayLayerName.edgeGlow, over: field)
        let visible = visibleGrid ?? .zero
        grid = Self.makeSheet(
            OverlayLayerName.grid, over: loupe?.picture == nil ? visible : loupe?.plan.enlarge(visible) ?? visible)

        root.name = OverlayLayerName.root
        root.frame = CGRect(origin: .zero, size: size)
        // The rest of AppKit counts from the bottom.
        root.isGeometryFlipped = true
        root.addSublayer(window)
        window.masksToBounds = true

        if let quickMode = frame.quickMode {
            addQuickMode(quickMode)
            return
        }
        addGrid()
        addLoupe()
        addGuidance()
        addReticle()
        addFreeMode()
        addStatus()
        addBadge()
    }

    // MARK: Motion

    /// The motion with which the overlay opens belongs to the whole grid and to Quick Mode.
    var opensWithMotion: Bool { theme.isAnimated && (visibleGrid == field || frame.quickMode != nil) }

    /// True if `other` shows the same row or square of the same grid.
    func hasSameChoice(as other: OverlayFrame) -> Bool {
        (frame.geometry, frame.stage, frame.selectedRegion) == (other.geometry, other.stage, other.selectedRegion)
    }

    /// True if a choice has hidden a part of the grid that `old` shows. Quick Mode and Free Mode are no such choice.
    func showsLess(than old: OverlayDrawing) -> Bool {
        guard let before = old.visibleGrid, frame.geometry == old.frame.geometry,
              frame.quickMode == nil, frame.freeMode == nil else { return false }
        // The last column can end a tiny step outside its row.
        return visibleGrid.map { before != $0 && before.insetBy(dx: -0.5, dy: -0.5).contains($0) } ?? true
    }

    /// Fades the grid out, without its chosen region. What `next` shows stays free, so that nothing dims it.
    func fadeOutGrid(below next: OverlayDrawing) {
        selectedRegion?.removeFromSuperlayer()
        OverlayOpening.end(in: grid)
        if let shown = next.visibleGrid {
            let around = CGMutablePath(), mask = CAShapeLayer()
            around.addRects([field, shown])
            mask.path = around
            mask.fillRule = .evenOdd
            grid.mask = mask
        }
        grid.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = gridStrength
        fade.duration = 0.14
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        grid.add(fade, forKey: "arpino.overlay.fadeOut")
    }

    // MARK: Parts

    /// A layer that carries others. Inside, places count from the top left of the display, wherever the layer lies.
    static func makeSheet(_ name: String, over place: CGRect) -> CALayer {
        let sheet = CALayer()
        sheet.name = name
        sheet.frame = place
        sheet.bounds = place
        return sheet
    }

    /// A line without a fill.
    func makeLine(
        _ name: String, path: CGPath, color: OverlayColor, width: CGFloat, cap: CAShapeLayerLineCap = .butt
    ) -> CAShapeLayer {
        let line = CAShapeLayer()
        line.name = name
        line.path = path
        line.fillColor = nil
        line.strokeColor = theme.color(color).cgColor
        line.lineWidth = width
        line.lineCap = cap
        line.contentsScale = scale
        return line
    }

    /// A short text on a rounded plate.
    func makePlate(
        _ text: String, name: String, frame: CGRect, font: NSFont, cornerRadius: CGFloat,
        foreground: OverlayColor, fill: OverlayColor
    ) -> CALayer {
        let plate = CALayer()
        plate.name = name
        plate.frame = frame
        plate.cornerRadius = cornerRadius
        plate.backgroundColor = theme.plate(fill).cgColor
        plate.addSublayer(makeText(text, font: font, color: theme.color(foreground).cgColor, in: plate.bounds))
        return plate
    }

    /// A text in the middle of a plate. The height of a capital letter counts for the middle, so that the letters of
    /// plates in a row stand on one line.
    func makeText(_ text: String, font: NSFont, color: CGColor, in plate: CGRect) -> CATextLayer {
        let label = CATextLayer()
        label.string = text
        label.alignmentMode = .center
        label.foregroundColor = color
        label.font = font
        label.fontSize = font.pointSize
        label.contentsScale = scale
        // The layer draws the baseline one ascender below its top.
        let top = plate.midY + font.capHeight / 2 - font.ascender
        label.frame = CGRect(
            origin: onPixels(CGPoint(x: plate.minX, y: top)),
            size: CGSize(width: plate.width, height: ceil(font.ascender - font.descender)))
        return label
    }

    /// The longest length of whole pixels that is not longer than this one.
    func inPixels(_ length: CGFloat) -> CGFloat { (length * scale).rounded(.down) / scale }

    /// The nearest place on whole pixels, for a layer in another one that begins at `origin`. Between two pixels, a
    /// letter looks soft.
    func onPixels(_ place: CGPoint, in origin: CGPoint = .zero) -> CGPoint {
        CGPoint(
            x: ((origin.x + place.x) * scale).rounded() / scale - origin.x,
            y: ((origin.y + place.y) * scale).rounded() / scale - origin.y)
    }
}

extension CGPath {
    /// A rectangle with round corners. If it is small, they are smaller too, as Core Graphics demands it.
    static func rounded(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let radius = max(0, min(radius, rect.width / 2, rect.height / 2))
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

extension NSFont {
    /// How wide this text is in one line.
    func width(of text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: self]).width }
}

extension ThemeColor {
    var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}
