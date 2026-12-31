import Foundation
import MerisiCore

// Port of MacRuntimeSafetyWatchdog.swift and MacSafetyPace.swift. The rule is
// unchanged: while a session is exposed, the UI thread renews the kernel's
// heartbeat lease every 100 ms and an independent timer on another thread
// checks the lease every 50 ms; a lease older than 300 ms trips the kernel,
// which fails open by itself without any help from the UI thread. When no
// session is exposed both timers slow to the backstop pace, so an idle Arpino
// wakes about once every two seconds. The clock is the kernel's injected
// `monotonicNowNanoseconds` (on Windows `nowNanoseconds()`, rule 7: one clock),
// so nothing here reads time.

/// Whether the safety timers must run at full pace right now (Mac:
/// `MacSafetyPace`). The kernel reports exposure under its own lock at the
/// instant a session is accepted or ends. A pace nothing has set stays engaged.
public final class WindowsSafetyPace: @unchecked Sendable {
    public static let installedApp = WindowsSafetyPace()

    private let lock = NSLock()
    private var engaged = true
    private var nextToken: UInt64 = 0
    private var followers: [UInt64: @Sendable () -> Void] = [:]

    public init() {}

    public var isEngaged: Bool { lock.withLock { engaged } }

    /// Returns at once: followers only rearm timers or queue work.
    public func set(_ engaged: Bool) {
        let followers: [@Sendable () -> Void] = lock.withLock {
            guard self.engaged != engaged else { return [] }
            self.engaged = engaged
            return Array(self.followers.values)
        }
        for follower in followers { follower() }
    }

    /// A follower reads `isEngaged` itself when it acts, so the last one to
    /// act applies the latest pace whatever order two changes arrived in.
    func follow(_ follower: @escaping @Sendable () -> Void) -> WindowsSafetyPaceFollowing {
        let token: UInt64 = lock.withLock {
            nextToken &+= 1
            followers[nextToken] = follower
            return nextToken
        }
        return WindowsSafetyPaceFollowing { [weak self] in
            self?.lock.withLock { _ = self?.followers.removeValue(forKey: token) }
        }
    }
}

final class WindowsSafetyPaceFollowing: @unchecked Sendable {
    private let lock = NSLock()
    private var end: (@Sendable () -> Void)?

    init(_ end: @escaping @Sendable () -> Void) { self.end = end }

    func cancel() {
        let end = lock.withLock {
            defer { self.end = nil }
            return self.end
        }
        end?()
    }
}

public protocol WindowsRuntimeSafetyWatchdogScheduledTask: AnyObject, Sendable {
    func cancel()
}

public protocol WindowsRuntimeSafetyWatchdogScheduling: AnyObject, Sendable {
    /// Must run `handler` on the UI thread: a stalled UI thread is what the
    /// watchdog exists to notice.
    func scheduleMainHeartbeat(
        intervalNanoseconds: UInt64,
        leewayNanoseconds: UInt64,
        handler: @escaping @Sendable () -> Void
    ) -> any WindowsRuntimeSafetyWatchdogScheduledTask

    /// Must run `handler` on a thread that never waits for the UI thread.
    func scheduleSafetyTick(
        intervalNanoseconds: UInt64,
        leewayNanoseconds: UInt64,
        handler: @escaping @Sendable () -> Void
    ) -> any WindowsRuntimeSafetyWatchdogScheduledTask
}

public final class WindowsRuntimeSafetyWatchdog: @unchecked Sendable {
    private struct ActiveRun {
        let id: UInt64
        let gate: WindowsRuntimeSafetyWatchdogRunGate
        var mainTask: (any WindowsRuntimeSafetyWatchdogScheduledTask)?
        var safetyTask: (any WindowsRuntimeSafetyWatchdogScheduledTask)?
        var isStopping: Bool
        /// The pace the installed timers were scheduled for.
        var engaged: Bool
    }

    private let renew: @Sendable () -> Bool
    private let tripped: @Sendable () -> Bool
    private let deliver: @Sendable () -> Void
    private let scheduler: any WindowsRuntimeSafetyWatchdogScheduling
    private let timing: RuntimeHeartbeatWatchdogTiming
    private let enqueueMain: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let onRunStopping: @Sendable () -> Void
    private let onTripped: @Sendable () -> Void
    private let pace: WindowsSafetyPace
    private var paceFollowing: WindowsSafetyPaceFollowing?
    /// Serializes pace changes. Never held while calling the runtime or kernel.
    private let paceLock = NSLock()
    private let lock = NSLock()
    private var nextRunID: UInt64 = 0
    private var activeRun: ActiveRun?

    /// `enqueueMain` posts work to the UI thread (`UIThread.post`).
    /// `onTripped` runs on the safety tick's own thread the moment the kernel
    /// has failed open, before anything waits for the UI thread. It must not
    /// call the runtime or the watchdog.
    public convenience init(
        runtime: AppRuntime,
        safetyKernel: SafetyKernelControlling,
        scheduler: any WindowsRuntimeSafetyWatchdogScheduling,
        timing: RuntimeHeartbeatWatchdogTiming = .production,
        enqueueMain: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void,
        onRunStopping: @escaping @Sendable () -> Void = {},
        onTripped: @escaping @Sendable () -> Void = {},
        pace: WindowsSafetyPace = WindowsSafetyPace()
    ) {
        self.init(renew: { runtime.renewSafetyHeartbeat() },
                  tripped: { safetyKernel.runtimeHeartbeatWatchdogTick() == .tripped },
                  deliver: { runtime.runtimeHeartbeatWatchdogDidTrip() },
                  scheduler: scheduler, timing: timing, enqueueMain: enqueueMain,
                  onRunStopping: onRunStopping, onTripped: onTripped, pace: pace)
    }

    // The public core has its own runtime types. Both hosts use the same
    // independent safety timer, UI heartbeat, idle pacing and shutdown gate.
    package init(
        renew: @escaping @Sendable () -> Bool, tripped: @escaping @Sendable () -> Bool,
        deliver: @escaping @Sendable () -> Void,
        scheduler: any WindowsRuntimeSafetyWatchdogScheduling,
        timing: RuntimeHeartbeatWatchdogTiming = .production,
        enqueueMain: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void,
        onRunStopping: @escaping @Sendable () -> Void = {},
        onTripped: @escaping @Sendable () -> Void = {},
        pace: WindowsSafetyPace = WindowsSafetyPace()
    ) {
        self.renew = renew
        self.tripped = tripped
        self.deliver = deliver
        self.pace = pace
        self.scheduler = scheduler
        self.timing = timing
        self.enqueueMain = enqueueMain
        self.onRunStopping = onRunStopping
        self.onTripped = onTripped
        paceFollowing = pace.follow { [weak self] in self?.applyPace() }
    }

    deinit { paceFollowing?.cancel() }

    @discardableResult
    public func start() -> Bool {
        let engaged = pace.isEngaged
        let run: ActiveRun? = lock.withLock {
            guard activeRun == nil else { return nil }
            nextRunID &+= 1
            let run = ActiveRun(
                id: nextRunID,
                gate: WindowsRuntimeSafetyWatchdogRunGate(),
                isStopping: false,
                engaged: engaged
            )
            activeRun = run
            return run
        }
        guard let run else { return false }

        let (mainTask, safetyTask) = scheduleTasks(gate: run.gate, engaged: engaged)

        let installed = lock.withLock {
            guard var active = activeRun, active.id == run.id, !active.isStopping else {
                return false
            }
            active.mainTask = mainTask
            active.safetyTask = safetyTask
            activeRun = active
            return true
        }
        guard installed else {
            run.gate.beginDeactivation()
            mainTask.cancel()
            safetyTask.cancel()
            run.gate.waitUntilDrained()
            return false
        }

        let started = run.gate.perform {
            renew()
        } == true
        guard started else {
            run.gate.beginDeactivation()
            // A pace change may already have replaced the timers. Marking the
            // run as stopping first keeps a later change from installing more.
            let installedTasks: (
                (any WindowsRuntimeSafetyWatchdogScheduledTask)?,
                (any WindowsRuntimeSafetyWatchdogScheduledTask)?
            ) = lock.withLock {
                guard var active = activeRun, active.id == run.id else { return (nil, nil) }
                active.isStopping = true
                activeRun = active
                return (active.mainTask, active.safetyTask)
            }
            mainTask.cancel()
            safetyTask.cancel()
            installedTasks.0?.cancel()
            installedTasks.1?.cancel()
            run.gate.waitUntilDrained()
            lock.withLock {
                guard activeRun?.id == run.id else { return }
                activeRun = nil
            }
            return false
        }
        // The pace may have changed while the timers were being installed.
        applyPace()
        return true
    }

    private func scheduleTasks(
        gate: WindowsRuntimeSafetyWatchdogRunGate, engaged: Bool
    ) -> (any WindowsRuntimeSafetyWatchdogScheduledTask, any WindowsRuntimeSafetyWatchdogScheduledTask) {
        // Full pace while a session is exposed; otherwise a slow backstop.
        let mainTask = scheduler.scheduleMainHeartbeat(
            intervalNanoseconds: engaged
                ? timing.mainHeartbeatIntervalNanoseconds : timing.idleIntervalNanoseconds,
            leewayNanoseconds: engaged
                ? timing.timerLeewayNanoseconds : timing.idleLeewayNanoseconds
        ) { [weak self] in
            self?.performMainHeartbeat(gate: gate)
        }
        let safetyTask = scheduler.scheduleSafetyTick(
            intervalNanoseconds: engaged
                ? timing.safetyTickIntervalNanoseconds : timing.idleIntervalNanoseconds,
            leewayNanoseconds: engaged
                ? timing.timerLeewayNanoseconds : timing.idleLeewayNanoseconds
        ) { [weak self] in
            self?.performSafetyTick(gate: gate)
        }
        return (mainTask, safetyTask)
    }

    /// Replaces the timers with ones for the current pace. The kernel calls
    /// this under its own lock, so nothing here may block or call the kernel.
    /// New timers are installed before the old ones are cancelled: there is
    /// never a moment without a watchdog. One heartbeat is queued for the UI
    /// thread so the lease renews at once when a session begins.
    private func applyPace() {
        let gate: WindowsRuntimeSafetyWatchdogRunGate? = paceLock.withLock {
            let engaged = pace.isEngaged
            let current: ActiveRun? = lock.withLock {
                guard let run = activeRun, !run.isStopping, run.mainTask != nil,
                      run.engaged != engaged
                else { return nil }
                return run
            }
            guard let current else { return nil }
            let (mainTask, safetyTask) = scheduleTasks(gate: current.gate, engaged: engaged)
            let replaced: (
                (any WindowsRuntimeSafetyWatchdogScheduledTask)?,
                (any WindowsRuntimeSafetyWatchdogScheduledTask)?
            )? = lock.withLock {
                guard var active = activeRun, active.id == current.id, !active.isStopping else {
                    return nil
                }
                let old = (active.mainTask, active.safetyTask)
                active.mainTask = mainTask
                active.safetyTask = safetyTask
                active.engaged = engaged
                activeRun = active
                return old
            }
            guard let replaced else {
                mainTask.cancel()
                safetyTask.cancel()
                return nil
            }
            replaced.0?.cancel()
            replaced.1?.cancel()
            return current.gate
        }
        guard let gate else { return }
        enqueueMain { [weak self, weak gate] in
            guard let gate else { return }
            self?.performMainHeartbeat(gate: gate)
        }
    }

    public func stop() {
        let state: (run: ActiveRun, beganStopping: Bool)? = lock.withLock {
            guard var run = activeRun else { return nil }
            let beganStopping = !run.isStopping
            run.isStopping = true
            activeRun = run
            return (run, beganStopping)
        }
        guard let state else { return }
        let run = state.run
        if state.beganStopping { onRunStopping() }

        // Keep this run registered while its gate drains, so a concurrent
        // start cannot admit a replacement beside an in-flight callback.
        run.gate.beginDeactivation()
        run.mainTask?.cancel()
        run.safetyTask?.cancel()
        run.gate.waitUntilDrained()
        lock.withLock {
            guard activeRun?.id == run.id else { return }
            activeRun = nil
        }
    }

    private func performMainHeartbeat(gate: WindowsRuntimeSafetyWatchdogRunGate) {
        gate.perform { _ = renew() }
    }

    private func performSafetyTick(gate: WindowsRuntimeSafetyWatchdogRunGate) {
        let result = gate.perform {
            tripped()
        }
        guard result == true else { return }
        onTripped()
        // The kernel has already failed open. Only the product-state
        // projection waits for the UI thread.
        enqueueMain { [weak self, weak gate] in
            guard let gate else { return }
            self?.deliverTrip(gate: gate)
        }
    }

    private func deliverTrip(gate: WindowsRuntimeSafetyWatchdogRunGate) {
        gate.perform { deliver() }
    }
}

private final class WindowsRuntimeSafetyWatchdogRunGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var active = true
    private var inFlightCount = 0

    func perform<T>(_ work: () -> T) -> T? {
        condition.lock()
        guard active else {
            condition.unlock()
            return nil
        }
        inFlightCount += 1
        condition.unlock()

        defer {
            condition.lock()
            inFlightCount -= 1
            if inFlightCount == 0 { condition.broadcast() }
            condition.unlock()
        }
        return work()
    }

    func beginDeactivation() {
        condition.lock()
        active = false
        condition.unlock()
    }

    func waitUntilDrained() {
        condition.lock()
        while inFlightCount > 0 { condition.wait() }
        condition.unlock()
    }
}

/// Rejects a heartbeat-stall status queued before an explicit runtime recovery
/// (Mac: `MacRuntimeHeartbeatStatusDeliveryGate`). Check it on the UI-thread
/// turn that would render the status and stop the hook.
public enum WindowsRuntimeHeartbeatStatusDeliveryGate {
    public static func shouldDeliver(
        _ status: RuntimeStatus,
        safetyKernel: SafetyKernelControlling
    ) -> Bool {
        status != .unavailable(.runtimeHeartbeatStalled) ||
            safetyKernel.runtimeHeartbeatWatchdogIsTripped()
    }
}

/// Production timers on Dispatch. The safety tick runs on its own queue. The
/// main heartbeat also fires on a queue, but its handler is posted to the UI
/// thread through `enqueueMain`, so it renews only while the UI thread is
/// answering. At most one post is outstanding: a stalled UI thread must not
/// collect a backlog that all runs at once when it wakes.
public final class DispatchWindowsRuntimeSafetyWatchdogScheduler:
    WindowsRuntimeSafetyWatchdogScheduling, @unchecked Sendable
{
    private let safetyQueue = DispatchQueue(
        label: "works.merisi.arpino.runtime-safety-watchdog",
        qos: .userInteractive
    )
    private let heartbeatQueue = DispatchQueue(
        label: "works.merisi.arpino.runtime-heartbeat-timer",
        qos: .userInteractive
    )
    private let enqueueMain: @Sendable (@escaping @Sendable () -> Void) -> Void

    public init(enqueueMain: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void) {
        self.enqueueMain = enqueueMain
    }

    public func scheduleMainHeartbeat(
        intervalNanoseconds: UInt64,
        leewayNanoseconds: UInt64,
        handler: @escaping @Sendable () -> Void
    ) -> any WindowsRuntimeSafetyWatchdogScheduledTask {
        let pending = WindowsPendingFlag()
        let enqueueMain = enqueueMain
        return schedule(
            queue: heartbeatQueue,
            intervalNanoseconds: intervalNanoseconds,
            leewayNanoseconds: leewayNanoseconds
        ) {
            guard pending.claim() else { return }
            enqueueMain {
                pending.release()
                handler()
            }
        }
    }

    public func scheduleSafetyTick(
        intervalNanoseconds: UInt64,
        leewayNanoseconds: UInt64,
        handler: @escaping @Sendable () -> Void
    ) -> any WindowsRuntimeSafetyWatchdogScheduledTask {
        schedule(
            queue: safetyQueue,
            intervalNanoseconds: intervalNanoseconds,
            leewayNanoseconds: leewayNanoseconds,
            handler: handler
        )
    }

    private func schedule(
        queue: DispatchQueue,
        intervalNanoseconds: UInt64,
        leewayNanoseconds: UInt64,
        handler: @escaping @Sendable () -> Void
    ) -> any WindowsRuntimeSafetyWatchdogScheduledTask {
        let source = DispatchSource.makeTimerSource(queue: queue)
        let interval = Self.dispatchInterval(intervalNanoseconds)
        source.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: Self.dispatchInterval(leewayNanoseconds)
        )
        source.setEventHandler(handler: handler)
        source.resume()
        return DispatchWindowsRuntimeSafetyWatchdogTask(source: source)
    }

    static func dispatchInterval(_ nanoseconds: UInt64) -> DispatchTimeInterval {
        .nanoseconds(Int(min(max(1, nanoseconds), UInt64(Int.max))))
    }
}

final class WindowsPendingFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = false

    /// True for the caller that sets the flag; false while one is outstanding.
    func claim() -> Bool {
        lock.withLock {
            guard !pending else { return false }
            pending = true
            return true
        }
    }

    func release() { lock.withLock { pending = false } }
}

private final class DispatchWindowsRuntimeSafetyWatchdogTask:
    WindowsRuntimeSafetyWatchdogScheduledTask, @unchecked Sendable
{
    private let lock = NSLock()
    private var source: DispatchSourceTimer?

    init(source: DispatchSourceTimer) { self.source = source }

    func cancel() {
        let source = lock.withLock {
            defer { self.source = nil }
            return self.source
        }
        source?.setEventHandler {}
        source?.cancel()
    }
}
