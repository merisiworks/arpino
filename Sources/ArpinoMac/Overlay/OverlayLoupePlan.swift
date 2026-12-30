import QuartzCore

/// Where the loupe lies, and which part of the screen it shows, in points of the display.
struct OverlayLoupePlan: Equatable, Sendable {
    let magnification: CGFloat
    /// The point that stays in place while everything grows around it. Usually it is the middle of the cell. Near an
    /// edge of the area it is closer to that edge or beyond it, so that the whole enlarged cell stays in the area.
    let anchor: CGPoint
    /// The place of the loupe.
    let destination: CGRect
    /// The part of the screen that the loupe shows.
    let source: CGRect

    /// `area` is where the loupe may lie: the display, or the part of it below the camera housing. `magnification` is
    /// more than 1, as the settings check it.
    init(cell: CGRect, area: CGRect, magnification: Double) {
        let factor = CGFloat(magnification)
        let enlarged = cell.scaled(by: factor).moved(into: area)
        // The point of the cell that has the same place in the enlarged cell.
        anchor = CGPoint(
            x: (factor * cell.minX - enlarged.minX) / (factor - 1),
            y: (factor * cell.minY - enlarged.minY) / (factor - 1))
        self.magnification = factor
        // The loupe also shows what is around the cell.
        let loupe = enlarged.scaled(by: 1.7)
        destination = CGRect(
            x: loupe.minX, y: loupe.minY,
            width: min(loupe.width, area.width), height: min(loupe.height, area.height)
        ).moved(into: area)
        // Rounding must not put an edge outside the display, because there is no picture of that. So the source is
        // smaller by a tiny step.
        source = destination.scaled(by: 1 / factor, around: anchor).insetBy(dx: 1e-6, dy: 1e-6)
    }

    func enlarge(_ place: CGRect) -> CGRect { place.scaled(by: magnification, around: anchor) }
    func shrink(_ place: CGRect) -> CGRect { place.scaled(by: 1 / magnification, around: anchor) }
    func shrink(_ place: CGPoint) -> CGPoint { shrink(CGRect(origin: place, size: .zero)).origin }

    /// Shows a layer at this position in its real size, where the loupe took it from.
    func shrinking(_ position: CGPoint) -> CATransform3D {
        let start = shrink(position)
        return CATransform3DConcat(
            CATransform3DMakeScale(1 / magnification, 1 / magnification, 1),
            CATransform3DMakeTranslation(start.x - position.x, start.y - position.y, 0))
    }
}

private extension CGRect {
    func scaled(by factor: CGFloat, around point: CGPoint) -> CGRect {
        CGRect(
            x: point.x + (minX - point.x) * factor, y: point.y + (minY - point.y) * factor,
            width: width * factor, height: height * factor)
    }

    /// Around its middle.
    func scaled(by factor: CGFloat) -> CGRect { scaled(by: factor, around: CGPoint(x: midX, y: midY)) }

    func moved(into area: CGRect) -> CGRect {
        CGRect(
            x: min(max(minX, area.minX), area.maxX - width), y: min(max(minY, area.minY), area.maxY - height),
            width: width, height: height)
    }
}
