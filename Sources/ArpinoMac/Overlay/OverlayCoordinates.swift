import ArpinoCore
import CoreGraphics

extension OverlayGeometry {
    /// Where the grid lies in a drawing of the whole display that has this size.
    func field(in display: CGSize) -> CGRect { place(of: targetFrame, in: display) }

    /// What the camera housing hides of that drawing. Nil without one.
    func cameraHousing(in display: CGSize) -> CGRect? {
        self.display.cameraHousing.map { place(of: $0, in: display) }
    }

    /// Where this part of the desktop lies in that drawing. As in the layers of the overlay, y grows downward.
    func place(of part: DesktopRect, in display: CGSize) -> CGRect {
        let whole = self.display.frame
        let across = display.width / whole.width, down = display.height / whole.height
        return CGRect(
            x: (part.x - whole.x) * across, y: (part.y - whole.y) * down,
            width: part.width * across, height: part.height * down)
    }
}

extension NormalizedGridRect {
    /// This part of the field, in points.
    func frame(in field: CGRect) -> CGRect {
        CGRect(
            x: field.minX + x * field.width, y: field.minY + y * field.height,
            width: width * field.width, height: height * field.height)
    }
}

extension NormalizedGridPoint {
    /// This position in the field, in points.
    func position(in field: CGRect) -> CGPoint {
        CGPoint(x: field.minX + x * field.width, y: field.minY + y * field.height)
    }
}
