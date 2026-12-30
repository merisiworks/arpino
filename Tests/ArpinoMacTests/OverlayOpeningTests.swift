import AppKit
@testable import ArpinoCore
import QuartzCore
import Testing

@testable import ArpinoMac

/// The motion with which the overlay opens: when it starts, goes on and ends, and how the grid unfolds.
@Suite("The opening motion")
@MainActor
struct OverlayOpeningTests {
    private let view = OverlayView(size: .oneDisplay)

    /// The opening motion of one property of a layer.
    private func motion(_ keyPath: String, of layer: CALayer?) -> CAPropertyAnimation? {
        layer?.animation(forKey: "arpino.overlay.opening.\(keyPath)") as? CAPropertyAnimation
    }

    private var fade: CABasicAnimation? { motion("opacity", of: view.layer) as? CABasicAnimation }
    private var settling: CABasicAnimation? {
        motion("transform.translation.y", of: view.drawing?.statusCard) as? CABasicAnimation
    }

    /// True if anything on the screen moves or fades.
    private var isMoving: Bool { view.layer?.isAnimated == true }

    private func layer(_ name: String) throws -> CALayer { try #require(view.layer?.layer(named: name)) }

    /// The steps of a motion.
    private func steps(_ keyPath: String, of layer: CALayer) throws -> [Any] {
        let motion = try #require(motion(keyPath, of: layer) as? CAKeyframeAnimation)
        #expect(motion.beginTime == fade?.beginTime && motion.duration == 0.6 && motion.keyTimes == nil)
        let steps = try #require(motion.values)
        #expect(steps.count == 17)
        return steps
    }

    // MARK: The overlay as a whole

    @Test("The overlay fades in within 0.6 seconds, while its status moves up into its place")
    func fadesIn() throws {
        let frame = try OverlayFrame.opening()
        view.show(frame)
        let fade = try #require(fade), settling = try #require(settling)
        #expect(fade.duration == 0.6 && fade.fromValue as? Int == 0 && fade.toValue == nil)
        #expect(view.layer?.opacity == 1)
        #expect(settling.isAdditive && settling.beginTime == fade.beginTime && settling.duration == 0.6)
        #expect(settling.fromValue as? Int == 10 && settling.toValue as? Int == 0)
    }

    @Test("All layers have their final places and colors from the start, so nothing has to happen at the end")
    func finalPlacesFromTheStart() throws {
        func description(of tree: CALayer) -> [String] {
            tree.allLayers.map { layer in
                let line = (layer as? CAShapeLayer)?.path?.boundingBoxOfPath
                let text = (layer as? CATextLayer)?.string as? String
                return "\(layer.name ?? "?") \(layer.frame) \(layer.opacity) \(line ?? .null) \(text ?? "")"
            }
        }
        view.show(try .opening())
        #expect(isMoving)
        let still = OverlayView(size: .oneDisplay)
        still.show(try .opening(uiAnimations: false))
        #expect(description(of: try #require(view.layer)) == description(of: try #require(still.layer)))
    }

    @Test("Without animations in Settings, and with Reduce Motion, everything appears at once",
          arguments: [(false, false), (true, true)])
    func withoutMotion(uiAnimations: Bool, reduceMotion: Bool) throws {
        let frame = try OverlayFrame.opening(uiAnimations: uiAnimations, reduceMotion: reduceMotion)
        view.show(frame)
        #expect(!isMoving && view.layer?.opacity == 1)
    }

    @Test("Quick Mode fades in too, and its labels stay in their places")
    func quickMode() throws {
        let hints = [OverlayQuickHint(text: "A", position: .init(x: 0.25, y: 0.4), selected: false)]
        view.show(try .opening().with(\.quickMode, .init(statusFragments: [.state("Quick Mode")], hints: hints)))
        #expect(fade != nil && settling != nil)
        #expect(view.canvas.allLayers.filter { $0.animationKeys() != nil } == [try #require(view.drawing?.statusCard)])
    }

    // MARK: When it starts and ends

    @Test("The motion starts when the overlay is on the screen, however long the preparation takes")
    func start() async throws {
        view.draw(try .opening(), scale: 2)
        // Nothing may flash up before the motion.
        #expect(!isMoving && view.layer?.opacity == 0)
        try await Task.sleep(for: .milliseconds(20))
        // Without a window, Core Animation throws every motion away when the changes end.
        CATransaction.begin()
        defer { CATransaction.commit() }
        let appearance = CACurrentMediaTime()
        view.didAppear()
        #expect(try #require(fade).beginTime >= appearance)
    }

    @Test("An overlay that hides before it was on the screen does not start to move")
    func hiddenBeforeTheStart() throws {
        view.draw(try .opening(), scale: 2)
        view.clear()
        view.didAppear()
        #expect(!isMoving)
    }

    @Test("The last drawing before the overlay is on the screen decides whether it moves")
    func lastDrawingDecides() throws {
        view.draw(try .opening(uiAnimations: false), scale: 2)
        view.draw(try .opening(), scale: 2)
        view.didAppear()
        #expect(isMoving)

        view.clear()
        view.draw(try .opening(), scale: 2)
        view.draw(try .opening(uiAnimations: false), scale: 2)
        view.didAppear()
        #expect(!isMoving && view.layer?.opacity == 1)
    }

    @Test("A new drawing during the motion goes on with it from the same start")
    func newDrawing() throws {
        let frame = try OverlayFrame.opening()
        view.show(frame)
        let start = try #require(fade).beginTime, lines = try layer(OverlayLayerName.gridLines)
        view.show(frame)
        #expect(fade?.beginTime == start && settling?.beginTime == start)
        #expect(try layer(OverlayLayerName.gridLines) !== lines)
        #expect(motion("path", of: try layer(OverlayLayerName.gridLines))?.beginTime == start)
    }

    @Test("A new drawing after the motion moves nothing")
    func newDrawingAfterTheMotion() async throws {
        let frame = try OverlayFrame.opening()
        view.show(frame)
        try await Task.sleep(for: .milliseconds(610))
        view.show(frame)
        #expect(!isMoving)
    }

    @Test("Animations that are turned off end the motion at once")
    func animationsTurnedOff() throws {
        view.show(try .opening())
        view.show(try .opening(uiAnimations: false))
        #expect(!isMoving && view.layer?.opacity == 1)
    }

    @Test("The first key ends the motion. Only an overlay that opens with the whole grid or Quick Mode has one")
    func onlyTheWholeGrid() throws {
        view.show(try .opening())
        view.show(.grid(after: ["A"]))
        #expect(fade == nil && settling == nil && view.layer?.opacity == 1)
        #expect(try layer(OverlayLayerName.gridLines).animationKeys() == nil)
        // The whole grid comes back with Backspace. That is no new opening.
        view.show(try .opening())
        #expect(!isMoving)

        view.clear()
        view.show(.grid(after: ["A", "S"]))
        #expect(fade == nil && settling == nil)
        view.clear()
        view.show(try .opening())
        #expect(isMoving)
    }

    @Test("An overlay that opened without a motion does not start one later")
    func noLateStart() throws {
        view.show(try .opening(reduceMotion: true))
        view.show(try .opening())
        #expect(!isMoving)
    }

    // MARK: How the grid unfolds

    /// Where a point of a layer appears if the layer has this transform.
    private func place(of point: CGPoint, in layer: CALayer, _ transform: Any) -> CGPoint {
        let transform = CATransform3DGetAffineTransform((transform as! NSValue).caTransform3DValue)
        let moved = CGPoint(x: point.x - layer.position.x, y: point.y - layer.position.y).applying(transform)
        return CGPoint(x: layer.position.x + moved.x, y: layer.position.y + moved.y)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    @Test("Lines, labels and glow unfold from the middle of the grid, and end exactly in their places")
    func unfolds() throws {
        view.show(try .opening())
        let middle = CGPoint(x: 720, y: 450)
        for name in [OverlayLayerName.border, OverlayLayerName.gridLines] {
            let line = try #require(layer(name) as? CAShapeLayer), box = try #require(line.path).boundingBoxOfPath
            let boxes = try steps("path", of: line).map { ($0 as! CGPath).boundingBoxOfPath }
            #expect(distance(CGPoint(x: boxes[0].midX, y: boxes[0].midY), middle) < 0.001)
            #expect(boxes[0].width > 0 && boxes[0].width < box.width / 10 && boxes[0].height < box.height / 10)
            expectRect(boxes[16], equals: box)
        }
        for name in [OverlayLayerName.labels, OverlayLayerName.edgeGlow] {
            let parts = try #require(layer(name).sublayers)
            #expect(parts.count > 100)
            for part in parts {
                let steps = try steps("transform", of: part)
                #expect(distance(place(of: part.position, in: part, steps[0]), middle) < 72)
                for corner in [part.frame.origin, CGPoint(x: part.frame.maxX, y: part.frame.maxY)] {
                    #expect(distance(place(of: corner, in: part, steps[16]), corner) < 0.000_1)
                }
            }
        }
    }

    @Test("Halfway, the middle of the grid is nearer than the corners, and the lines are visibly bent")
    func bendsTowardThePerson() throws {
        view.show(try .opening())
        let labels = try #require(layer(OverlayLayerName.labels).sublayers)
        func size(of label: CALayer) throws -> CGFloat {
            (try steps("transform", of: label)[8] as! NSValue).caTransform3DValue.m11
        }
        // The label of cell HH is near the middle, and that of AA is in the corner.
        #expect(try size(of: labels[5 * 16 + 5]) > size(of: labels[0]) * 1.5)

        // The upper end of the grid lines lies on a curve. Its middle is above both ends.
        let lines = try steps("path", of: try layer(OverlayLayerName.border))[8] as! CGPath
        let box = lines.boundingBoxOfPath
        let corner = try steps("transform", of: labels[0])[8]
        #expect(place(of: labels[0].position, in: labels[0], corner).y - box.minY > 28 + 14)
    }

    @Test("In every step, the pieces of the glow lie along the bent border, and nobody sees a gap between them")
    func glowFollowsTheBorder() throws {
        view.show(try .opening())
        let boxes = try steps("path", of: try layer(OverlayLayerName.border)).map { ($0 as! CGPath).boundingBoxOfPath }
        // The upper pieces, from left to right.
        let pieces = try #require(layer(OverlayLayerName.edgeGlow).sublayers).filter { $0.frame.minY == 0 }
        #expect(pieces.count == 32 && pieces.first?.frame.minX == 0 && pieces.last?.frame.maxX == 1_440)
        let motions = try pieces.map { try steps("transform", of: $0) }
        for step in 0..<17 {
            func ends(of index: Int, y: CGFloat) -> (left: CGPoint, right: CGPoint) {
                let piece = pieces[index], motion = motions[index][step]
                return (place(of: CGPoint(x: piece.frame.minX, y: y), in: piece, motion),
                        place(of: CGPoint(x: piece.frame.maxX, y: y), in: piece, motion))
            }
            for index in 1..<32 {
                for y in [0, 16] as [CGFloat] {
                    #expect(distance(ends(of: index - 1, y: y).right, ends(of: index, y: y).left) < 0.75)
                }
            }
            #expect(abs(ends(of: 16, y: 0).left.y - boxes[step].minY) < 0.75)
        }
    }

    @Test("The glow flares up once while the grid unfolds")
    func glowFlaresUp() throws {
        view.show(try .opening())
        let glow = try layer(OverlayLayerName.edgeGlow)
        let flare = try #require(motion("opacity", of: glow) as? CAKeyframeAnimation)
        #expect(flare.keyTimes == [0, 0.4, 1] && flare.duration == 0.6 && flare.beginTime == fade?.beginTime)
        let strengths = try #require(flare.values as? [NSNumber]).map(\.floatValue)
        #expect(strengths[0] == 0 && strengths[1] > glow.opacity && strengths[2] == glow.opacity)
    }
}
