@testable import ArpinoCore
import Testing

@Suite("Free Mode scrolls by whole lines and whole pixels")
struct FreeModeScrollTests {
    var pixels = FreeModeScrollPixels()

    /// What is posted after the page should scroll this far to the right and down.
    private mutating func scroll(_ right: Double, _ down: Double) -> PointerPixelScrollDelta? {
        pixels.add(FreeModeDistance(x: right, y: down))
    }

    private func delta(_ right: Int32, _ down: Int32) -> PointerPixelScrollDelta {
        // On macOS, up and left are positive.
        PointerPixelScrollDelta(horizontal: -right, vertical: -down)
    }

    @Test("Each press of a scroll key scrolls this many lines", arguments: [
        (.up, 0, 3), (.down, 0, -3), (.left, 3, 0), (.right, -3, 0),
    ] as [(Direction, Int32, Int32)])
    func lines(direction: Direction, horizontal: Int32, vertical: Int32) {
        #expect(PointerLineScrollDelta(direction, lines: 3)
            == PointerLineScrollDelta(horizontal: horizontal, vertical: vertical))
    }

    @Test("What is less than a pixel stays for the next step")
    mutating func remainder() {
        #expect(scroll(2, -3) == delta(2, -3))
        #expect(scroll(0.4, 0.6) == nil)
        #expect(scroll(0.4, 0.6) == delta(0, 1))
        #expect(scroll(0.4, 0) == delta(1, 0))
        #expect(scroll(-1.2, 0) == delta(-1, 0), "0.2 were left from before")
    }

    @Test("Ten steps of a tenth make one pixel, although a tenth has no exact binary form", arguments: [1.0, -1])
    mutating func rounding(sign: Double) {
        for _ in 0..<3 {
            for _ in 0..<9 { #expect(scroll(sign * 0.1, -sign * 0.1) == nil) }
            #expect(scroll(sign * 0.1, -sign * 0.1) == delta(Int32(sign), -Int32(sign)))
        }
    }

    @Test("Only a rounding error counts as a whole pixel", arguments: [1.0, -1])
    mutating func nearlyAPixel(sign: Double) {
        for value in [1 - 4 * 1.0.ulp, 1 + 4 * 1.0.ulp] {
            pixels = FreeModeScrollPixels()
            #expect(scroll(sign * value, 0) == delta(Int32(sign), 0))
        }
        pixels = FreeModeScrollPixels()
        #expect(scroll(sign * (1 - 8 * 1.0.ulp), 0) == nil)
        #expect(scroll(0, sign * .leastNonzeroMagnitude) == nil)
    }

    @Test("Also of many tiny steps, nothing is lost")
    mutating func manySteps() {
        for _ in 1..<300 { #expect(scroll(1.0 / 300, 0) == nil) }
        #expect(scroll(1.0 / 300, 0) == delta(1, 0), "not one step later")
    }

    @Test("One event scrolls at most 100 pixels, and the rest of them is lost")
    mutating func limit() {
        #expect(scroll(250.5, -250.5) == delta(100, -100))
        #expect(scroll(0.25, -0.25) == nil)
        #expect(scroll(0.25, -0.25) == delta(1, -1))
    }
}
