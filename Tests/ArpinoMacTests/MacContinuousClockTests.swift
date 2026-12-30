@testable import ArpinoMac
import Testing

@Test("The clock runs, and does not go back")
func continuousClockRuns() {
    let first = MacContinuousClock.system.nowNanoseconds(), second = MacContinuousClock.system.nowNanoseconds()
    #expect(first > 0 && second >= first && second < .max)
    #expect(eventually { MacContinuousClock.system.nowNanoseconds() > second })
}

@Test("Ticks become nanoseconds. Without a usable result the time is the greatest one, so every deadline has passed")
func continuousClockConvertsTicks() {
    func nanoseconds(ticks: UInt64, _ numerator: UInt64, _ denominator: UInt64) -> UInt64 {
        MacContinuousClock(rawTicks: { ticks }, numerator: numerator, denominator: denominator).nowNanoseconds()
    }
    #expect(nanoseconds(ticks: 24, 125, 3) == 1_000)
    // The product has more than 64 bits, and the result has not.
    #expect(nanoseconds(ticks: .max, 125, 250) == UInt64.max / 2)
    #expect(nanoseconds(ticks: 1, 0, 1) == .max)
    #expect(nanoseconds(ticks: 1, 1, 0) == .max)
    #expect(nanoseconds(ticks: 2, .max, 1) == .max)
}
