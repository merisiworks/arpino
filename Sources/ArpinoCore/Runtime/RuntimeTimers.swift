import Foundation

/// The timers of the runtime. Tests replace them, so that no test has to wait.
///
/// Each part has its own, because a step that waits for macOS must not delay the check of the held keys.
struct RuntimeTimers {
    /// A key stays down until its nudge begins.
    var nudge: any TimerScheduling = DispatchTimers()
    /// From one step of Free Mode to the next, and the pause in a pickup.
    var steps: any TimerScheduling = DispatchTimers()
    /// The end of Free Mode without a key, the end of the search for a window, and the moment from which the person has
    /// seen Free Mode.
    var limits: any TimerScheduling = DispatchTimers()
    var heldKeys: any TimerScheduling = DispatchTimers()
}

public protocol RuntimeCancellation: AnyObject, Sendable {
    func cancel()
}

/// A timer or a search that was started for something which can end first. What is added after that end is cancelled at
/// once, so it does not matter which of the two comes first.
final class CancellableWork: @unchecked Sendable {
    private let lock = NSLock()
    /// Nil after the end.
    private var parts: [any RuntimeCancellation]? = []

    var isCancelled: Bool { lock.withLock { parts == nil } }

    func add(_ part: any RuntimeCancellation) {
        let isLate = lock.withLock { () -> Bool in
            parts?.append(part)
            return parts == nil
        }
        if isLate { part.cancel() }
    }

    func cancel() {
        let open = lock.withLock { () -> [any RuntimeCancellation] in
            defer { parts = nil }
            return parts ?? []
        }
        for part in open { part.cancel() }
    }
}

public protocol TimerScheduling: AnyObject, Sendable {
    @discardableResult
    func schedule(afterNanoseconds: UInt64, action: @escaping @Sendable () -> Void) -> any RuntimeCancellation

    /// For a moment instead of a wait. The check of the held keys needs it, because it must not come too late.
    @discardableResult
    func schedule(until deadline: RuntimeDeadline, action: @escaping @Sendable () -> Void) -> any RuntimeCancellation
}

extension TimerScheduling {
    @discardableResult
    public func schedule(
        until deadline: RuntimeDeadline, action: @escaping @Sendable () -> Void
    ) -> any RuntimeCancellation {
        schedule(afterNanoseconds: deadline.remainingNanoseconds(), action: action)
    }
}

/// A moment on the clock of the one who set it. The timer asks for the time that is left only when it starts, so no
/// time gets lost on the way to it.
public struct RuntimeDeadline: Sendable {
    let dueNanoseconds: UInt64
    private let clock: @Sendable () -> UInt64

    public init(dueNanoseconds: UInt64, clock: @escaping @Sendable () -> UInt64) {
        self.dueNanoseconds = dueNanoseconds
        self.clock = clock
    }

    /// Zero once the moment has passed.
    public func remainingNanoseconds() -> UInt64 {
        let now = clock()
        return dueNanoseconds > now ? dueNanoseconds - now : 0
    }
}

extension UInt64 {
    /// The time on a clock that is this many nanoseconds later. It is never more than the clock can show.
    public func later(by nanoseconds: UInt64) -> UInt64 {
        let (time, overflow) = addingReportingOverflow(nanoseconds)
        return overflow ? .max : time
    }
}

public final class DispatchTimers: TimerScheduling, @unchecked Sendable {
    private let queue = DispatchQueue(label: "works.merisi.arpino.timers")

    public init() {}

    public func schedule(
        afterNanoseconds: UInt64, action: @escaping @Sendable () -> Void
    ) -> any RuntimeCancellation {
        arm(at: .now() + .nanoseconds(Int(clamping: afterNanoseconds)), action: action)
    }

    /// Reads the timer's clock first and the deadline's clock second. The time between the two reads can therefore only
    /// make the timer fire earlier, never later.
    public func schedule(
        until deadline: RuntimeDeadline, action: @escaping @Sendable () -> Void
    ) -> any RuntimeCancellation {
        let now = DispatchTime.now()
        return arm(at: now + .nanoseconds(Int(clamping: deadline.remainingNanoseconds())), action: action)
    }

    private func arm(at wake: DispatchTime, action: @escaping @Sendable () -> Void) -> any RuntimeCancellation {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let cancellation = DispatchTimerCancellation(timer: timer)
        timer.setEventHandler {
            guard cancellation.claimFire() else { return }
            action()
        }
        timer.schedule(deadline: wake)
        timer.resume()
        return cancellation
    }
}

/// Either the timer fires or it is cancelled, never both.
private final class DispatchTimerCancellation: RuntimeCancellation, @unchecked Sendable {
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?

    init(timer: DispatchSourceTimer) { self.timer = timer }

    func cancel() { _ = claimFire() }

    /// True for the first caller only.
    func claimFire() -> Bool {
        let timer = lock.withLock { () -> DispatchSourceTimer? in
            defer { self.timer = nil }
            return self.timer
        }
        guard let timer else { return false }
        timer.setEventHandler {}
        timer.cancel()
        return true
    }
}
