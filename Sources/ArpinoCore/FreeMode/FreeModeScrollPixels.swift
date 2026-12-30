extension PointerLineScrollDelta {
    /// What one press of a scroll key scrolls.
    init(_ direction: Direction, lines: Int) {
        let lines = Int32(lines)
        self = switch direction {
        case .up: Self(horizontal: 0, vertical: lines)
        case .down: Self(horizontal: 0, vertical: -lines)
        case .left: Self(horizontal: lines, vertical: 0)
        case .right: Self(horizontal: -lines, vertical: 0)
        }
    }
}

/// Turns distances into whole pixels and keeps the rest of each axis for the next step.
struct FreeModeScrollPixels: Sendable {
    /// One axis. The correction holds what floating-point addition loses, so that ten steps of 0.1 pixels make one
    /// pixel.
    private struct Axis {
        private var remainder = 0.0
        private var correction = 0.0

        /// The whole pixels after this step, but no more than one event can scroll.
        mutating func add(_ distance: Double) -> Int32 {
            let increment = distance - correction
            let sum = remainder + increment
            let snapped = Self.snapToWholePixel(sum, increment: increment)
            let whole = snapped.rounded(.towardZero)
            correction = snapped == sum ? (sum - remainder) - increment : 0
            remainder = snapped - whole
            let limit = Double(PointerEffectPlan.longestScroll)
            return Int32(min(max(whole, -limit), limit))
        }

        /// A sum that misses a whole pixel only by a rounding error counts as that pixel. Real fractions are far larger
        /// than this limit, and nothing near zero becomes a pixel.
        private static func snapToWholePixel(_ value: Double, increment: Double) -> Double {
            let nearest = value.rounded()
            let tolerance = 4 * max(1, abs(value), abs(increment)).ulp
            return nearest != 0 && abs(value - nearest) <= tolerance ? nearest : value
        }
    }

    private var horizontal = Axis()
    private var vertical = Axis()

    /// Nil if it is less than one pixel so far.
    mutating func add(_ distance: FreeModeDistance) -> PointerPixelScrollDelta? {
        let pixels = PointerPixelScrollDelta(
            horizontal: horizontal.add(-distance.x), vertical: vertical.add(-distance.y))
        return pixels == PointerPixelScrollDelta(horizontal: 0, vertical: 0) ? nil : pixels
    }
}
