import Foundation

/// Watches from a thread of its own that nothing takes too long while Arpino
/// holds something. When it does, the rescue of the run that is stuck fires
/// here, on this thread, which waits for nothing the stuck thread may hold.
///
/// Two lanes: `keys`, the input thread's decisions, and `pointer`, writing to
/// Arpino's own mouse. While nothing is held no lane is armed and this thread
/// sleeps for good, so ordinary typing never wakes it.
public final class LinuxStuckGuard: @unchecked Sendable {
    public enum Lane: Sendable { case keys, pointer }
    private struct Watch {
        var rescue: LinuxRescue?
        var start: UInt64?
    }

    /// How long one step may take. With `look` this frees everything within
    /// 0.6 seconds of the moment something got stuck.
    public static let limit: UInt64 = 500_000_000
    static let look: TimeInterval = 0.1

    private let now: @Sendable () -> UInt64
    private let condition = NSCondition()
    private var keys = Watch(), pointer = Watch()
    private var ended = false

    public init(now: @escaping @Sendable () -> UInt64) {
        self.now = now
        Thread { [self] in
            Thread.current.name = "arpino.guard"
            run()
        }.start()
    }

    /// A step begins. Each step gets the full time.
    public func begin(_ lane: Lane) { change(lane) { $0.start = now() } }
    public func end(_ lane: Lane) { change(lane) { $0.start = nil } }
    /// Call before taking anything, and with nil once nothing is held.
    public func arm(_ lane: Lane, _ rescue: LinuxRescue?) { change(lane) { $0.rescue = rescue } }

    /// Ends the thread.
    public func finish() { condition.withLock { ended = true; condition.signal() } }

    private var isArmed: Bool { keys.rescue != nil || pointer.rescue != nil }

    private func change(_ lane: Lane, _ body: (inout Watch) -> Void) {
        condition.withLock {
            let wasArmed = isArmed
            switch lane {
            case .keys: body(&keys)
            case .pointer: body(&pointer)
            }
            if !wasArmed, isArmed { condition.signal() }
        }
    }

    private func stuck(_ watch: Watch) -> LinuxRescue? {
        guard let start = watch.start else { return nil }
        let time = now()
        return time > start && time - start > Self.limit ? watch.rescue : nil
    }

    private func run() {
        condition.lock()
        while !ended {
            guard isArmed else { condition.wait(); continue }
            _ = condition.wait(until: Date(timeIntervalSinceNow: Self.look))
            guard !ended, let rescue = stuck(keys) ?? stuck(pointer) else { continue }
            (keys, pointer) = (Watch(), Watch())
            condition.unlock()
            rescue.fire()
            condition.lock()
        }
        condition.unlock()
    }
}
