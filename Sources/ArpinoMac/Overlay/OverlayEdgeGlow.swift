import ArpinoCore
import QuartzCore

/// The "Rainbow edge glow": a band of light along the edge of the whole grid, bright at the edge and soft on the inner
/// side. It is only decoration, and its colors have no meaning.
@MainActor
enum OverlayEdgeGlow {
    /// The opacity at rest. For a moment while the overlay opens, the band has its full strength.
    static let restingOpacity = 0.72
    /// Around the edge, from the middle of the top clockwise: blue, purple, pink, amber.
    private static let colors = ["#5B8CFF", "#A06BFF", "#FF6FB1", "#FFB547"].compactMap { ThemeColor($0) }

    /// The places count from the corner of the grid.
    private typealias Pieces = [(place: CGRect, image: CGImage)]
    /// What was drawn last. The next grid usually has the same size.
    private static var last: (size: CGSize, scale: CGFloat, pieces: Pieces)?

    /// The band in short pieces, so that it can bend with the grid while the overlay opens.
    static func makePieces(around field: CGRect, scale: CGFloat) -> [CALayer] {
        if last?.size != field.size || last?.scale != scale {
            last = (field.size, scale, draw(field.size, scale: scale))
        }
        return (last?.pieces ?? []).map { place, image in
            let piece = CALayer()
            piece.frame = place.offsetBy(dx: field.minX, dy: field.minY)
            piece.contents = image
            // With soft edges, a thin line would show between two pieces that do not lie on whole pixels.
            piece.edgeAntialiasingMask = []
            return piece
        }
    }

    // MARK: Drawing

    /// The upper and the lower side have the full width, and the other two lie between them.
    private static func draw(_ size: CGSize, scale: CGFloat) -> Pieces {
        let depth = min(16, min(size.width, size.height) / 4), height = size.height - 2 * depth
        let sides = [
            CGRect(x: 0, y: 0, width: size.width, height: depth),
            CGRect(x: 0, y: size.height - depth, width: size.width, height: depth),
            CGRect(x: 0, y: depth, width: depth, height: height),
            CGRect(x: size.width - depth, y: depth, width: depth, height: height),
        ]
        return sides.flatMap { side -> Pieces in
            guard let image = draw(side, of: size, depth: depth, scale: scale) else { return [] }
            // Each piece stays straight. 32 of them look bent, on a very large display too.
            let isLyingDown = side.width == size.width, length = isLyingDown ? image.width : image.height
            let count = min(32, length)
            return (0..<count).compactMap { index in
                let start = length * index / count, end = length * (index + 1) / count
                let pixels = isLyingDown
                    ? CGRect(x: start, y: 0, width: end - start, height: image.height)
                    : CGRect(x: 0, y: start, width: image.width, height: end - start)
                let place = CGRect(
                    x: side.minX + pixels.minX / scale, y: side.minY + pixels.minY / scale,
                    width: pixels.width / scale, height: pixels.height / scale)
                return image.cropping(to: pixels).map { (place, $0) }
            }
        }
    }

    /// One side of the band. Its colors lie around the middle of the grid as on a wheel.
    private static func draw(_ side: CGRect, of size: CGSize, depth: CGFloat, scale: CGFloat) -> CGImage? {
        let pixels = CGRect(x: 0, y: 0, width: (side.width * scale).rounded(), height: (side.height * scale).rounded())
        // As in the layers of the overlay, y grows downward. The grid begins at (0, 0).
        let toPixels = CGAffineTransform(
            a: scale, b: 0, c: 0, d: -scale, tx: -side.minX * scale, ty: pixels.height + side.minY * scale)
        func makeContext(_ space: CGColorSpace, _ alpha: CGImageAlphaInfo) -> CGContext? {
            CGContext(
                data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: alpha.rawValue)
        }
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let wheel = CGGradient(
                  colorsSpace: sRGB, colors: (colors + colors.prefix(1)).map(\.cgColor) as CFArray, locations: nil),
              let strengths = makeContext(CGColorSpaceCreateDeviceGray(), .none),
              let band = makeContext(sRGB, .premultipliedLast)
        else { return nil }

        strengths.concatenate(toPixels)
        // Each step covers all of the one before it but its outermost pixel. So the strength follows the round corners.
        for distance in stride(from: 0, through: depth, by: 1 / scale) {
            let place = CGRect(origin: .zero, size: size).insetBy(dx: distance, dy: distance)
            strengths.addPath(.rounded(place, radius: OverlayDrawing.cornerRadius - distance))
            strengths.setFillColor(gray: strength(at: (distance + 0.5 / scale) / depth), alpha: 1)
            strengths.fillPath()
        }
        guard let mask = strengths.makeImage() else { return nil }
        band.clip(to: pixels, mask: mask)
        band.concatenate(toPixels)
        CGContextDrawConicGradient(band, wheel, CGPoint(x: size.width / 2, y: size.height / 2), -.pi / 2)
        return band.makeImage()
    }

    /// The strength at a distance from the edge, as a part of the depth: full at first, then a soft fall to zero.
    private static func strength(at distance: CGFloat) -> CGFloat {
        guard distance > 0.15 else { return 1 }
        let part = min(1, (distance - 0.15) / 0.85), rest = 1 - part * part * (3 - 2 * part)
        return rest * rest
    }
}
