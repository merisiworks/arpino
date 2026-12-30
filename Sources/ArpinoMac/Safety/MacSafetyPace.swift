import Foundation

/// How often the safety checks run: often while a session is open, and seldom while none is, which is nearly always. An
/// idle Arpino would otherwise wake the Mac many times a second. Five checks follow the pace:
///
/// - The main thread answers (`MacRuntimeSafetyWatchdog`): its heartbeat and the check every 100 ms, else every 2 s.
/// - The login session is usable (`MacRuntimeLifecycleSafetyMonitor`): 100 ms, else 2 s.
/// - No app protects its typing (`MacSecureInputSessionGuard`): 100 ms, else never.
/// - The permission is on (`MacPermissionCenter`): 100 ms, else 500 ms.
/// - The keyboard tap may go on (`MacActivationTap`): 100 ms, else 2 s.
///
/// The kernel sets the pace itself, under its own lock, at the moment when a session opens or ends. The checks run
/// often until a kernel says otherwise.
public final class MacSafetyPace: @unchecked Sendable {
    /// The pace that the app's kernel sets.
    public static let shared = MacSafetyPace()

    private let lock = NSLock()
    private var engaged = true
    private var nextToken: UInt64 = 0
    private var followers: [UInt64: @Sendable () -> Void] = [:]

    /// True while the checks must run often.
    var isEngaged: Bool { lock.withLock { engaged } }

    /// The kernel calls this under its lock. So a follower may only reset a timer or queue work, and must not call the
    /// kernel.
    func set(_ engaged: Bool) {
        let followers: [@Sendable () -> Void] = lock.withLock {
            guard self.engaged != engaged else { return [] }
            self.engaged = engaged
            return Array(self.followers.values)
        }
        for follower in followers { follower() }
    }

    /// Calls `follower` at each change. Two changes can reach it in the wrong order, so it reads `isEngaged` itself,
    /// under a lock of its own. The last call then always applies the latest pace.
    func follow(_ follower: @escaping @Sendable () -> Void) -> MacCancellation {
        let token: UInt64 = lock.withLock {
            nextToken &+= 1
            followers[nextToken] = follower
            return nextToken
        }
        return MacCancellation { [weak self] in
            self?.lock.withLock { _ = self?.followers.removeValue(forKey: token) }
        }
    }
}

/// A repeating check on a queue that follows the pace: at once when a session opens and then every `interval`
/// nanoseconds, and every `idleInterval` while none is open. Without an `idleInterval` it does not wake the Mac at all
/// then.
final class MacPacedTimer: @unchecked Sendable {
    private let timer: DispatchSourceTimer
    private let pace: MacSafetyPace
    private let interval: Int
    private let idleInterval: Int?
    private let rearmLock = NSLock()
    private var following: MacCancellation?

    init(queue: DispatchQueue, pace: MacSafetyPace, interval: Int, idleInterval: Int?,
         check: @escaping @Sendable () -> Void) {
        timer = DispatchSource.makeTimerSource(queue: queue)
        self.pace = pace
        self.interval = interval
        self.idleInterval = idleInterval
        timer.setEventHandler(handler: check)
        following = pace.follow { [weak self] in self?.rearm() }
    }

    /// Call this once, and before the timer is released.
    func start() {
        rearm()
        timer.resume()
    }

    func cancel() {
        following?.cancel()
        timer.cancel()
    }

    /// `schedule` only resets the timer. It never runs the check on the caller's thread, which may hold the kernel's
    /// lock.
    private func rearm() {
        rearmLock.withLock {
            if pace.isEngaged {
                timer.schedule(deadline: .now(), repeating: .nanoseconds(interval),
                               leeway: .nanoseconds(min(interval / 10, 10_000_000)))
            } else if let idleInterval {
                // A slow check may drift a little, so the system can batch it with other wakeups. A fast one may not.
                timer.schedule(deadline: .now() + .nanoseconds(idleInterval),
                               repeating: .nanoseconds(idleInterval),
                               leeway: .nanoseconds(idleInterval / 4))
            } else {
                timer.schedule(deadline: .distantFuture, repeating: .never)
            }
        }
    }
}
