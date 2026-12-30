import AppKit
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// The "Rainbow edge glow": a band of light along the edge of the whole grid. `OverlayOpeningTests` is about its
/// motion.
@Suite("The edge glow")
@MainActor
struct OverlayEdgeGlowTests {
    private func theme(glow: Bool) throws -> VisualTheme { try .with(["appearance.edgeGlow": .boolean(glow)]) }

    // MARK: Where it is

    @Test("The glow lies above the backdrop and below the lines, in pieces that cover the edge exactly once")
    func place() throws {
        let grid = try #require(OverlayFrame.grid().layers(size: .oneDisplay).layer(named: OverlayLayerName.grid))
        #expect(grid.sublayers?.prefix(3).map(\.name) == [
            OverlayLayerName.backdrop, OverlayLayerName.edgeGlow, OverlayLayerName.border,
        ])
        let pieces = try #require(grid.layer(named: OverlayLayerName.edgeGlow)?.sublayers).map(\.frame)
        let area = pieces.reduce(0) { $0 + $1.width * $1.height }
        #expect(abs(area - (1_440 * 900 - 1_408 * 868)) < 0.001)
        for (index, piece) in pieces.enumerated() {
            #expect(CGRect(origin: .zero, size: .oneDisplay).contains(piece))
            #expect(pieces.dropFirst(index + 1).allSatisfy { $0.intersection(piece).isEmpty })
        }
    }

    @Test("There is no glow if it is switched off, after the first key, and in Free Mode")
    func absent() throws {
        let freeMode = OverlayFreeMode(FreeModeHeldKeys(), origin: NormalizedGridPoint(x: 0.5, y: 0.5))
        for frame in [
            OverlayFrame.grid(theme: try theme(glow: false)), .grid(after: ["A"]), .grid(.fullGrid, freeMode: freeMode),
        ] {
            #expect(frame.layers().layer(named: OverlayLayerName.edgeGlow) == nil)
        }
    }

    @Test("Without the glow, everything else looks the same")
    func changesNothingElse() throws {
        func rest(glow: Bool) throws -> [String] {
            let root = OverlayFrame.grid(theme: try theme(glow: glow)).layers()
            root.layer(named: OverlayLayerName.edgeGlow)?.removeFromSuperlayer()
            return root.allLayers.map { "\($0.name ?? "?") \($0.frame) \($0.opacity)" }
        }
        #expect(try rest(glow: true) == rest(glow: false))
    }

    // MARK: How it looks

    /// The color of the glow at a point of an overlay of this size.
    private func color(at point: CGPoint, size: CGSize) throws -> NSColor {
        let pieces = OverlayEdgeGlow.makePieces(around: CGRect(origin: .zero, size: size), scale: 2)
        let piece = try #require(pieces.first { $0.frame.contains(point) })
        let picture = NSBitmapImageRep(cgImage: piece.contents as! CGImage)
        return try #require(picture.colorAt(
            x: Int((point.x - piece.frame.minX) * 2), y: Int((point.y - piece.frame.minY) * 2)))
    }

    @Test("The glow is brightest at the edge and ends softly after 16 points")
    func softEnd() throws {
        let strengths = try stride(from: 0.25, to: 16, by: 0.5).map {
            try color(at: CGPoint(x: 720, y: $0), size: .oneDisplay).alphaComponent
        }
        #expect(strengths[0] > 0.99 && strengths[16] < 0.5 && strengths[20] < 0.2 && strengths[31] < 0.01)
        // It only gets weaker, and never by a visible step.
        #expect(zip(strengths, strengths.dropFirst()).allSatisfy { $1 <= $0 && $0 - $1 < 0.1 })
        // It is as strong at the other three sides.
        for edge in [CGPoint(x: 720, y: 899.75), CGPoint(x: 0.25, y: 450), CGPoint(x: 1_439.75, y: 450)] {
            #expect(try color(at: edge, size: .oneDisplay).alphaComponent > 0.99)
        }
    }

    @Test("The glow follows the round corners of the grid, in the small preview in Settings too",
          arguments: [CGSize.oneDisplay, CGSize(width: 480, height: 300)])
    func roundCorners(size: CGSize) throws {
        for isRight in [false, true] {
            for isLow in [false, true] {
                func opacity(at distance: CGFloat) throws -> CGFloat {
                    try color(at: CGPoint(
                        x: isRight ? size.width - distance : distance, y: isLow ? size.height - distance : distance
                    ), size: size).alphaComponent
                }
                // The corner has a radius of 12 points, so on the diagonal the grid begins after 3.5 points.
                #expect(try opacity(at: 0.25) == 0 && opacity(at: 2.25) == 0)
                #expect(try opacity(at: 4.25) > 0.95)
            }
        }
    }

    @Test("The glow has another color on each side")
    func colors() throws {
        let hues = try [
            CGPoint(x: 720, y: 0.25), CGPoint(x: 1_439.75, y: 450),
            CGPoint(x: 720, y: 899.75), CGPoint(x: 0.25, y: 450),
        ].map { try #require(color(at: $0, size: .oneDisplay).usingColorSpace(.sRGB)).hueComponent }
        for (index, hue) in hues.enumerated() {
            #expect(hues.dropFirst(index + 1).allSatisfy { abs($0 - hue) > 0.05 })
        }
    }

    @Test("The band is drawn once for a size")
    func drawnOnce() {
        let field = CGRect(x: 0, y: 0, width: 800, height: 500)
        func pictures(_ field: CGRect) -> [CGImage] {
            OverlayEdgeGlow.makePieces(around: field, scale: 2).map { $0.contents as! CGImage }
        }
        let first = pictures(field)
        #expect(zip(first, pictures(field.offsetBy(dx: 40, dy: 30))).allSatisfy { $0 === $1 })
        #expect(zip(first, pictures(field.insetBy(dx: 1, dy: 1))).allSatisfy { $0 !== $1 })
    }

    @Test("In the drawn overlay, the glow shines at all four sides, and the middle has none")
    func shines() throws {
        let size = CGSize(width: 480, height: 300)
        let root = OverlayFrame.grid(theme: try theme(glow: true)).layers(size: size)
        let bright = try root.picture(size: size)
        try #require(root.layer(named: OverlayLayerName.edgeGlow)).removeFromSuperlayer()
        let plain = try root.picture(size: size)
        func light(_ x: Int, _ y: Int) -> CGFloat {
            func sum(_ picture: NSBitmapImageRep) -> CGFloat {
                guard let color = picture.colorAt(x: x, y: y) else { return 0 }
                return color.redComponent + color.greenComponent + color.blueComponent
            }
            return sum(bright) - sum(plain)
        }
        // One point at the edge and one 12 points further in, both between two labels.
        for (edge, inside) in [
            ((240, 1), (240, 13)), ((240, 298), (240, 286)), ((1, 150), (13, 150)), ((478, 150), (466, 150)),
        ] {
            #expect(light(edge.0, edge.1) > 0.4)
            #expect(light(edge.0, edge.1) > light(inside.0, inside.1) * 4 + 0.1)
        }
        #expect(abs(light(240, 60)) < 0.02)
    }
}
