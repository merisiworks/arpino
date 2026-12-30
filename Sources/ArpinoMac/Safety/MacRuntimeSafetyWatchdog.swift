import Foundation
import ArpinoCore

/// Ends an open session when the main thread no longer answers. Otherwise a button could stay down, and the keys of an
/// open mode would go nowhere.
///
/// A timer on a thread of its own does two things every 100 ms: it asks the kernel if the last heartbeat is older than
/// a second, and it asks the main thread for the next one. While no session is open, it does so every 2 s
/// (`MacSafetyPace`).
///
/// The kernel measures the time, on a clock that also runs while the Mac sleeps. When a heartbeat is late, the kernel
/// at once releases its buttons and keeps no key any more. Then the runtime hears of it, also from this thread. So it
/// keeps no key either that waits behind a click. Only the overlay stays until the main thread answers again.
public final class MacRuntimeSafetyWatchdog: @unchecked Sendable {
    static let intervalNanoseconds = 100_000_000
    /// Longer than the limit of the heartbeat. If the timer ever stays slow by mistake, the mode closes.
    static let idleIntervalNanoseconds = 2_000_000_000

    private let runtime: AppRuntime
    private let safetyKernel: any RuntimeHeartbeatChecking
    private let pace: MacSafetyPace
    private let queue = DispatchQueue(label: "works.merisi.arpino.runtime-safety-watchdog", qos: .userInteractive)
    private let lock = NSLock()
    private var timer: MacPacedTimer?
    private var following: MacCancellation?
    /// Wakes the main thread for a heartbeat, also while a menu or an alert is open. Work of the main queue does not
    /// always run then.
    private var heartbeat: CFRunLoopSource?

    public init(runtime: AppRuntime, safetyKernel: any RuntimeHeartbeatChecking, pace: MacSafetyPace = .shared) {
        self.runtime = runtime
        self.safetyKernel = safetyKernel
        self.pace = pace
    }

    /// Call this once.
    public func start() {
        var context = CFRunLoopSourceContext()
        // The source keeps this object until `stop`.
        context.info = Unmanaged.passUnretained(self).toOpaque()
        context.retain = { UnsafeRawPointer(Unmanaged<AnyObject>.fromOpaque($0!).retain().toOpaque()) }
        context.release = { Unmanaged<AnyObject>.fromOpaque($0!).release() }
        context.perform = {
            Unmanaged<MacRuntimeSafetyWatchdog>.fromOpaque($0!).takeUnretainedValue().runtime.renewSafetyHeartbeat()
        }
        let heartbeat = CFRunLoopSourceCreate(nil, 0, &context)
        CFRunLoopAddSource(CFRunLoopGetMain(), heartbeat, .commonModes)
        let timer = MacPacedTimer(queue: queue, pace: pace, interval: Self.intervalNanoseconds,
                                  idleInterval: Self.idleIntervalNanoseconds) { [weak self] in self?.check() }
        // The kernel can also find a late heartbeat by itself and end the session. The slow pace then begins, so this
        // tells the runtime at once.
        let following = pace.follow { [weak self, queue] in queue.async { [weak self] in self?.check() } }
        lock.withLock { (self.heartbeat, self.timer, self.following) = (heartbeat, timer, following) }
        requestHeartbeat()
        timer.start()
    }

    /// Runs on the thread of the timer.
    private func check() {
        if safetyKernel.runtimeHeartbeatWatchdogTick() == .tripped { runtime.runtimeHeartbeatWatchdogDidTrip() }
        requestHeartbeat()
    }

    /// Does not wait for the main thread, which may be stuck.
    public func stop() {
        let (heartbeat, timer, following) = lock.withLock {
            defer { (self.heartbeat, self.timer, self.following) = (nil, nil, nil) }
            return (self.heartbeat, self.timer, self.following)
        }
        following?.cancel()
        timer?.cancel()
        heartbeat.map(CFRunLoopSourceInvalidate)
    }

    /// Two requests before the next heartbeat count as one.
    private func requestHeartbeat() {
        guard let heartbeat = lock.withLock({ self.heartbeat }) else { return }
        CFRunLoopSourceSignal(heartbeat)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
