import AppKit
import ArpinoCore

/// The content of the overlay's panel: the drawing of the current frame, with a translucent material below its grid.
///
/// For each frame, `draw` comes first. Then the panel goes to the front, and then comes `didAppear`. Motion, VoiceOver
/// and the pictures of the loupe start only there, because a frame that is not on screen can still be dropped.
@MainActor
final class OverlayView: NSView {
    /// Holds the material and the grid, because the screen shines through both together.
    private let gridPane = NSView()
    private let material = NSVisualEffectView()
    private let gridCanvas = NSView()
    /// Carries the grid. It counts from the top, as the root of a drawing does.
    private let gridSheet = CALayer()
    /// Holds the drawing, above the grid.
    private let canvas = NSView()
    private let loupe: OverlayLoupe?
    /// Lets VoiceOver say this. Tests record it instead.
    private let announce: @MainActor (String) -> Void

    /// What is on screen. Nil while the overlay is hidden.
    private(set) var drawing: OverlayDrawing?
    /// The grid that the last choice has narrowed. It fades out below the new one.
    private var leaving: CALayer?
    private var isInFront = false
    /// Nil after the motion has ended.
    private var opening: OverlayOpening?
    /// The last frame that VoiceOver knows.
    private var announced: OverlayFrame?

    init(loupe: OverlayLoupe? = nil, announce: @escaping @MainActor (String) -> Void = say) {
        self.loupe = loupe
        self.announce = announce
        super.init(frame: .zero)
        for view in [self, gridPane, gridCanvas, canvas] {
            view.wantsLayer = true
            // AppKit does not touch the opacity of a layer that it has not made.
            view.layer = CALayer()
        }
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        gridSheet.isGeometryFlipped = true
        gridCanvas.layer?.addSublayer(gridSheet)
        gridPane.subviews = [material, gridCanvas]
        subviews = [gridPane, canvas]
        loupe?.redraw = { [weak self] in
            guard let self, let drawing else { return }
            draw(drawing.frame, scale: drawing.scale, start: drawing.start, pointer: drawing.pointer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Draws a frame in place of the one before it.
    func draw(_ frame: OverlayFrame, scale: CGFloat, pointer: CGPoint? = nil) {
        // After a step of an arrow key, for example, the choice is the same, and it does not light up again.
        let old = drawing.flatMap { $0.hasSameChoice(as: frame) ? $0 : nil }
        draw(frame, scale: scale, start: old?.start ?? CACurrentMediaTime(), pointer: pointer)
    }

    private func draw(_ frame: OverlayFrame, scale: CGFloat, start: CFTimeInterval, pointer: CGPoint?) {
        let new = OverlayDrawing(
            of: frame, size: bounds.size, scale: scale, start: start, corners: drawing?.corners ?? OverlayCorners(),
            loupe: loupe?.view(of: frame, size: bounds.size), pointer: pointer)
        withoutActions {
            for view in [gridPane, gridCanvas, canvas] { view.frame = bounds }
            gridSheet.frame = bounds
            canvas.layer?.addSublayer(new.root)
            if new.visibleGrid != nil, new.openLoupe == nil {
                // On the material, the grid shares the opacity of the pane.
                new.grid.opacity = 1
                gridSheet.addSublayer(new.grid)
            }
            if let old = drawing { remove(old, below: new) }
            drawing = new
            updateMaterial()
            // Only the whole grid and Quick Mode open with a motion. All that shows less appears at once.
            if !new.opensWithMotion || opening?.isOver == true { endOpening() }
            opening?.unfold(new)
            updateOpacity()
        }
    }

    /// The panel is in front, with the drawing in it.
    func didAppear() {
        guard let drawing else { return }
        if !isInFront {
            isInFront = true
            withoutActions {
                updateOpacity()
                if drawing.opensWithMotion, let layer {
                    let opening = OverlayOpening()
                    opening.fadeIn(layer)
                    opening.unfold(drawing)
                    self.opening = opening
                }
            }
        }
        if let news = drawing.frame.announcement(after: announced) { announce(news) }
        announced = drawing.frame
        loupe?.didAppear(in: drawing)
    }

    /// Forgets the frame. Its status can hold a search that someone typed, and the loupe a picture of the screen.
    func clear() {
        loupe?.hide()
        withoutActions {
            canvas.layer?.sublayers = nil
            gridSheet.sublayers = nil
            endOpening()
        }
        drawing = nil
        leaving = nil
        isInFront = false
        announced = nil
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// VoiceOver takes this from an app in the background only while it is in a window of that app.
    private static func say(_ news: String) {
        // What it still says is about an older frame, so it stops there.
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: news, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    // MARK: Parts

    private func updateOpacity() {
        guard let drawing else { return }
        gridPane.layer?.opacity = drawing.gridOpacity
        // The motion starts once the panel is in front. Nothing may flash up before that.
        layer?.opacity = !isInFront && drawing.opensWithMotion ? 0 : 1
    }

    /// The material lies below the visible part of the grid.
    private func updateMaterial() {
        guard let drawing else { return }
        material.isHidden = !drawing.theme.isTranslucent || drawing.visibleGrid == nil || drawing.openLoupe != nil
        guard let place = drawing.visibleGrid else { return }
        // The drawing counts from the top, and this view from the bottom.
        material.frame = CGRect(x: place.minX, y: bounds.maxY - place.maxY, width: place.width, height: place.height)
        material.maskImage = place == drawing.field ? Self.roundCorners : nil
    }

    /// Cuts the corners of the material as round as those of the grid. The middle stretches to any size.
    private static let roundCorners: NSImage = {
        let radius = OverlayDrawing.cornerRadius, side = 2 * radius + 1
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { place in
            NSColor.black.setFill()
            NSBezierPath(cgPath: .rounded(place, radius: radius)).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()

    /// Takes the old drawing out. If a choice has hidden a part of its grid, that part first fades out below the new
    /// one. No key, no hide and no click waits for it.
    private func remove(_ old: OverlayDrawing, below new: OverlayDrawing) {
        old.root.removeFromSuperlayer()
        old.grid.removeFromSuperlayer()
        // What fades out already goes on while the same part of the grid is drawn again.
        guard old.visibleGrid != new.visibleGrid else { return }
        leaving?.removeFromSuperlayer()
        leaving = nil
        guard isInFront, new.theme.isAnimated, new.showsLess(than: old) else { return }
        // A loupe goes at once. The grid fades out where it lay before the loupe opened.
        let plain = old.openLoupe == nil ? old : OverlayDrawing(of: old.frame, size: bounds.size, scale: old.scale)
        plain.fadeOutGrid(below: new)
        gridSheet.insertSublayer(plain.grid, at: 0)
        leaving = plain.grid
    }

    private func endOpening() {
        opening = nil
        layer?.removeAllAnimations()
    }
}
