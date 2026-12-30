import Darwin

/// Nanoseconds on a clock that never goes back and that also runs while the Mac sleeps. The answer is `.max` when macOS
/// gives no valid time base or the number does not fit. Every deadline has then passed, so the first check of the
/// kernel ends a session, and nothing is posted.
public struct MacContinuousClock: Sendable {
    public static let system = MacContinuousClock()

    private let rawTicks: @Sendable () -> UInt64
    private let numerator: UInt64
    private let denominator: UInt64

    private init() {
        var info = mach_timebase_info_data_t()
        let result = mach_timebase_info(&info)
        rawTicks = { mach_continuous_time() }
        if result == KERN_SUCCESS {
            numerator = UInt64(info.numer)
            denominator = UInt64(info.denom)
        } else {
            numerator = 0
            denominator = 0
        }
    }

    init(
        rawTicks: @escaping @Sendable () -> UInt64,
        numerator: UInt64,
        denominator: UInt64
    ) {
        self.rawTicks = rawTicks
        self.numerator = numerator
        self.denominator = denominator
    }

    public func nowNanoseconds() -> UInt64 {
        guard numerator > 0, denominator > 0 else { return .max }
        let product = rawTicks().multipliedFullWidth(by: numerator)
        guard product.high < denominator else { return .max }
        return denominator.dividingFullWidth(product).quotient
    }
}
