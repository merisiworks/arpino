@testable import ArpinoCore

// What the scroll keys of Free Mode scroll with the default settings. On macOS, up and left are positive.

extension PointerLineScrollDelta {
    // One press scrolls three lines.
    static let up = PointerLineScrollDelta(horizontal: 0, vertical: 3)
    static let down = PointerLineScrollDelta(horizontal: 0, vertical: -3)
    static let right = PointerLineScrollDelta(horizontal: -3, vertical: 0)
}

extension PointerPixelScrollDelta {
    static func down(_ pixels: Int32) -> PointerPixelScrollDelta {
        PointerPixelScrollDelta(horizontal: 0, vertical: -pixels)
    }

    static func right(_ pixels: Int32) -> PointerPixelScrollDelta {
        PointerPixelScrollDelta(horizontal: -pixels, vertical: 0)
    }
}
