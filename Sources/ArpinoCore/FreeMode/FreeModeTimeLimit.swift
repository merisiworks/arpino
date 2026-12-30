import Foundation

/// Closes Free Mode after a time without a key.
///
/// The pointer's queue asks right before an event whether that time is over. So the limit has its own lock and never
/// waits for the runtime.
final class FreeModeTimeLimit: @unchecked Sendable {
    private let lock = NSLock()
    private let duration: UInt64?
    private var due: UInt64?

    /// While the drag key has an item. It must not drop only because the person thinks for a while.
    static var unlimited: FreeModeTimeLimit { FreeModeTimeLimit(seconds: nil, now: 0) }

    init(seconds: Double?, now: UInt64) {
        duration = seconds.map { UInt64(($0 * 1_000_000_000).rounded(.up)) }
        renew(at: now)
    }

    /// A key went down or up, so the time starts again.
    func renew(at now: UInt64) {
        lock.withLock { due = duration.map(now.later) }
    }

    /// Nil without a limit. Zero once the time is over.
    func remaining(at now: UInt64) -> UInt64? {
        lock.withLock { due.map { $0 > now ? $0 - now : 0 } }
    }
}
