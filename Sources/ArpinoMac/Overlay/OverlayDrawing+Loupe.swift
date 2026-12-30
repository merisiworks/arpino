import AppKit
import ArpinoCore
import QuartzCore

/// The loupe shows the chosen cell larger while the person picks one of its small cells. It is a picture of the screen
/// below the grid, and the grid grows with it around the same point. So each label lies over the content that its small
/// cell covers. Labels, lines and marks keep their size, so that they leave the content between them visible.
extension OverlayDrawing {
    /// The loupe, once it has a picture.
    var openLoupe: Loupe? { loupe?.picture == nil ? nil : loupe }

    /// Where the person sees this part of the window. The loupe shows everything in its source larger, but nothing
    /// outside its own place.
    func seen(_ place: CGRect) -> CGRect {
        guard let plan = openLoupe?.plan, plan.source.contains(CGPoint(x: place.midX, y: place.midY))
        else { return place }
        return plan.enlarge(place).intersection(plan.destination)
    }

    /// The picture below the grid.
    mutating func addLoupe() {
        guard let loupe else { return }
        // The status makes room at once, and not when the picture is there.
        keptFree.append(loupe.plan.destination)
        guard let content = loupe.picture else { return }
        let plan = loupe.plan, radius: CGFloat = 10

        let shadow = CALayer()
        shadow.name = OverlayLayerName.loupe
        shadow.frame = plan.destination
        shadow.shadowColor = .black
        shadow.shadowOpacity = 0.35
        shadow.shadowRadius = 14
        shadow.shadowOffset = .zero
        shadow.shadowPath = .rounded(shadow.bounds, radius: radius)
        let picture = CALayer()
        picture.name = OverlayLayerName.loupePicture
        picture.frame = shadow.bounds
        picture.contents = content
        picture.masksToBounds = true
        picture.cornerRadius = radius
        picture.borderWidth = 1.5
        picture.borderColor = theme.color(.border).cgColor
        shadow.addSublayer(picture)
        root.insertSublayer(shadow, below: grid)

        growWithLoupe(shadow, "transform", from: plan.shrinking(shadow.position))
        growWithLoupe(grid, "position", from: plan.shrink(grid.position))
        growWithLoupe(grid, "bounds", from: plan.shrink(grid.bounds))
        for part in grid.sublayers ?? [] where part !== labels {
            growWithLoupe(part, "transform", from: plan.shrinking(part.position))
        }
        for label in labels.sublayers ?? [] {
            growWithLoupe(label, "position", from: plan.shrink(label.position))
        }
    }

    /// At first everything has its real size. It grows slowly at the start and at the end.
    func growWithLoupe(_ layer: CALayer, _ keyPath: String, from start: Any) {
        let duration = 0.42
        guard let loupe = openLoupe, theme.isAnimated, CACurrentMediaTime() < loupe.openedAt + duration
        else { return }
        let growth = CABasicAnimation(keyPath: keyPath)
        growth.fromValue = start
        growth.beginTime = loupe.openedAt
        growth.duration = duration
        growth.timingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        layer.add(growth, forKey: "arpino.overlay.loupe.\(keyPath)")
    }
}
