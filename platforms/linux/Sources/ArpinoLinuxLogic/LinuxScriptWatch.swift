/// How long the script inside the compositor may keep Arpino waiting, and how
/// soon another one is tried. It owes a sign of life after it was started and
/// after every reply to it, whether or not that reply was a question.
public struct LinuxScriptWatch: Sendable {
    /// No question is answered in time for anyone after this.
    public static let shortest: UInt64 = 100_000_000
    /// A compositor that is slow for a while gets more time with each attempt.
    public static let longest: UInt64 = 1_600_000_000

    private var misses = 0
    private var notBefore: UInt64 = 0

    public init() {}

    private var patience: UInt64 { min(Self.shortest << min(misses, 10), Self.longest) }

    /// When a script that has owed a sign of life `since` then is given up.
    public func givesUp(since: UInt64) -> UInt64 { since + patience }

    /// Whether it is to be replaced. Counts as a miss when it is.
    public mutating func isOverdue(since: UInt64, at now: UInt64) -> Bool {
        guard now >= givesUp(since: since) else { return false }
        misses += 1
        return true
    }

    /// The compositor would not even start one.
    public mutating func didNotStart(at now: UInt64) {
        notBefore = now + patience
        misses += 1
    }

    /// When the next one may be started.
    public var nextStart: UInt64 { notBefore }

    /// A question was answered.
    public mutating func answered() { self = LinuxScriptWatch() }
}
