import ArpinoCore
import QuartzCore

/// The motion with which the overlay opens. It fades in while the grid unfolds from its middle: small and flat at
/// first, bent toward the person on the way, and flat in its place at the end. Meanwhile the edge glow flares up, and
/// the status moves into its place.
///
/// Core Animation gets the whole motion in advance and plays it on its own. The layers have their final places and
/// colors from the start, and no key and no click waits for the end of the motion. So it can neither delay a key nor
/// change where a click lands.
@MainActor
struct OverlayOpening {
    private static let duration: CFTimeInterval = 0.6

    let start = CACurrentMediaTime()

    var isOver: Bool { CACurrentMediaTime() >= start + Self.duration }

    /// Fades in from nothing to the opacity of the layer.
    func fadeIn(_ layer: CALayer) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        add(fade, to: layer)
    }

    /// Adds the motion to a drawing. If the overlay is drawn anew before the motion ends, the new layers go on with it.
    func unfold(_ drawing: OverlayDrawing) {
        if let card = drawing.statusCard {
            // An offset that shrinks to zero.
            let settling = CABasicAnimation(keyPath: "transform.translation.y")
            settling.fromValue = 10
            settling.toValue = 0
            settling.isAdditive = true
            add(settling, to: card)
        }
        guard drawing.visibleGrid != nil else { return }
        let surfaces = (0...16).map { BentSurface(field: drawing.field, progress: Double($0) / 16) }
        func move(_ layer: CALayer, _ keyPath: String, _ value: (BentSurface) -> Any) {
            let motion = CAKeyframeAnimation(keyPath: keyPath)
            motion.values = surfaces.map(value)
            add(motion, to: layer)
        }
        for case let line as CAShapeLayer in drawing.grid.sublayers ?? [] {
            guard let path = line.path else { continue }
            let strokes = path.points(closerThan: max(drawing.field.width, drawing.field.height) / 32)
            move(line, "path") { surface in
                let bent = CGMutablePath()
                for stroke in strokes { bent.addLines(between: stroke.map { CGPoint(surface.place(of: $0)) }) }
                return bent
            }
        }
        for label in drawing.labels.sublayers ?? [] { move(label, "transform") { $0.move(label.position) } }
        for piece in drawing.edgeGlow.sublayers ?? [] { move(piece, "transform") { $0.bend(piece.frame) } }

        let flare = CAKeyframeAnimation(keyPath: "opacity")
        flare.values = [0, drawing.theme.surfaceOpacity, drawing.edgeGlow.opacity]
        flare.keyTimes = [0, 0.4, 1]
        flare.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        add(flare, to: drawing.edgeGlow, timing: nil)
    }

    private func add(
        _ motion: CAPropertyAnimation, to layer: CALayer,
        timing: CAMediaTimingFunction? = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
    ) {
        motion.beginTime = start
        motion.duration = Self.duration
        motion.timingFunction = timing
        layer.add(motion, forKey: "arpino.overlay.opening.\(motion.keyPath ?? "")")
    }

    /// Ends the motion of these layers at once.
    static func end(in layer: CALayer) {
        layer.removeAllAnimations()
        layer.sublayers?.forEach(end)
    }
}

private typealias Point = SIMD2<Double>

/// The surface on which the grid lies in one step of the motion, as a person in front of its middle sees it. The middle
/// comes forward while the edge stays behind, most of all after 60 percent of the motion.
private struct BentSurface {
    private let middle: Point
    private let half: Point
    private let size: Double
    private let bend: Double

    init(field: CGRect, progress: Double) {
        middle = Point(field.midX, field.midY)
        half = Point(field.width / 2, field.height / 2)
        size = 0.035 + 0.965 * progress
        bend = 0.3629 * sin(.pi * (progress < 0.6 ? progress / 1.2 : (progress - 0.2) / 0.8))
    }

    /// How large something looks at this point.
    private func scale(at point: Point) -> Double {
        let distance = (point - middle) / half
        return size / (1 - bend * (1 - 1.1 * (distance * distance).sum()))
    }

    func place(of point: Point) -> Point { middle + (point - middle) * scale(at: point) }

    /// Moves a layer at this position with the surface, without bending it.
    func move(_ position: CGPoint) -> CATransform3D {
        let point = Point(position), offset = place(of: point) - point, scale = scale(at: point)
        return CATransform3DConcat(
            CATransform3DMakeScale(scale, scale, 1), CATransform3DMakeTranslation(offset.x, offset.y, 0))
    }

    /// Lays a layer with this frame on the surface. Its edges stay straight.
    func bend(_ frame: CGRect) -> CATransform3D {
        func corner(_ x: Double, _ y: Double) -> Point { place(of: Point(x, y)) }
        let topLeft = corner(frame.minX, frame.minY), topRight = corner(frame.maxX, frame.minY)
        let bottomLeft = corner(frame.minX, frame.maxY), bottomRight = corner(frame.maxX, frame.maxY)
        let across = (topRight - topLeft + bottomRight - bottomLeft) / (2 * frame.width)
        let down = (bottomLeft - topLeft + bottomRight - topRight) / (2 * frame.height)
        let offset = (topLeft + topRight + bottomLeft + bottomRight) / 4 - Point(frame.midX, frame.midY)
        return CATransform3DMakeAffineTransform(CGAffineTransform(
            a: across.x, b: across.y, c: down.x, d: down.y, tx: offset.x, ty: offset.y))
    }
}

private extension SIMD2<Double> {
    init(_ point: CGPoint) { self.init(point.x, point.y) }
}

private extension CGPoint {
    init(_ point: SIMD2<Double>) { self.init(x: point.x, y: point.y) }
}

private extension CGPath {
    /// The strokes of this path as points that are so close to each other that a straight line can bend.
    func points(closerThan distance: CGFloat) -> [[SIMD2<Double>]] {
        var strokes: [[Point]] = []
        func addLine(to end: Point) {
            guard let start = strokes.last?.last else { return }
            let way = end - start, count = max(1, ((way * way).sum().squareRoot() / distance).rounded(.up))
            for step in stride(from: 1, through: count, by: 1) {
                strokes[strokes.count - 1].append(start + way * (step / count))
            }
        }
        // Without curves, because they are flat pieces already.
        flattened(threshold: 0.05).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint: strokes.append([Point(element.pointee.points[0])])
            case .addLineToPoint: addLine(to: Point(element.pointee.points[0]))
            case .closeSubpath: strokes.last?.first.map(addLine)
            default: break
            }
        }
        return strokes
    }
}
