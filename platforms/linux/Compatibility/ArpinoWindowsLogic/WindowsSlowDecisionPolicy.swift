import Foundation

/// Decides when slow hook decisions are a fault. Windows removes a hook whose
/// callback runs past its limit (300 ms by default), so a very slow decision is
/// a real danger; one decision a little over 100 ms (a page fault, a busy
/// moment) is not worth taking the keyboard away for.
///
/// Every decision of 100 ms or more is recorded. The hook is stopped only when
/// one decision takes 250 ms or more, or three decisions of 100 ms or more fall
/// within 10 seconds. Times are on the app's one clock (rule 7).
public struct WindowsSlowDecisionPolicy: Equatable, Sendable {
    public static let recordThresholdNanoseconds: UInt64 = 100_000_000
    public static let singleStopThresholdNanoseconds: UInt64 = 250_000_000
    public static let repeatedCount = 3
    public static let repeatedWindowNanoseconds: UInt64 = 10_000_000_000

    public enum Outcome: Equatable, Sendable {
        /// Below 100 ms: not a slow decision, nothing recorded.
        case ignored
        /// Recorded; the app keeps running.
        case recorded
        /// Stop the hook (the existing fault path).
        case stopHook
    }

    /// Every slow decision seen so far.
    public private(set) var recordedCount = 0
    public private(set) var worstNanoseconds: UInt64 = 0
    /// Times of recent slow decisions, for the repeat rule.
    private var recentTimes: [UInt64] = []

    public init() {}

    /// Performance-counter ticks as nanoseconds, without overflowing 64 bits
    /// (a counter can be far past 10^10 ticks, and the multiply is by 10^9).
    /// The counter measures how long a decision took; it is never a "now".
    public static func nanoseconds(performanceTicks ticks: UInt64, frequency: UInt64) -> UInt64 {
        guard frequency > 0 else { return 0 }
        let whole = ticks / frequency
        let rest = ticks % frequency
        return whole &* 1_000_000_000 &+ rest &* 1_000_000_000 / frequency
    }

    public mutating func record(durationNanoseconds: UInt64, at now: UInt64) -> Outcome {
        guard durationNanoseconds >= Self.recordThresholdNanoseconds else { return .ignored }
        recordedCount += 1
        worstNanoseconds = max(worstNanoseconds, durationNanoseconds)
        // Keep only what is inside the window; a clock that moved backwards
        // keeps the entry rather than losing evidence.
        recentTimes.removeAll { $0 <= now && now - $0 >= Self.repeatedWindowNanoseconds }
        recentTimes.append(now)
        if durationNanoseconds >= Self.singleStopThresholdNanoseconds
            || recentTimes.count >= Self.repeatedCount {
            // A new run of evidence starts after the hook is stopped.
            recentTimes.removeAll()
            return .stopHook
        }
        return .recorded
    }
}
