import Foundation

// The runtime reports to the kernel while a session is open. If it stops, the kernel ends the session. It opens none
// again until the runtime has started again.
extension SafetyKernel {
    /// How long the runtime may be silent. A Mac that is short of memory can hold up the main thread for some tenths of
    /// a second, and that is no failure.
    public static let heartbeatLimitNanoseconds: UInt64 = 1_000_000_000

    /// Tells the platform when a session is open, so that its watchdog and its safety checks can rest at other times.
    ///
    /// The observer is called under the kernel's lock, on any thread, in the order of the changes, and once at the
    /// start. It must return at once and never call the kernel. Set it before the kernel starts.
    public func setRuntimeHeartbeatExposureObserver(_ observer: (@Sendable (Bool) -> Void)?) {
        lock.withLock {
            runtimeHeartbeatExposureObserver = observer
            observer?(runtimeHeartbeatExposureActive)
        }
    }

    @discardableResult
    func renewRuntimeHeartbeat() -> Bool {
        lock.withLock {
            guard started, !runtimeHeartbeatTripped else { return false }
            let now = monotonicNowNanoseconds()
            // While a mode is open, a late report counts as none.
            if runtimeHeartbeatExposureActive, !runtimeHeartbeatIsFreshLocked(at: now) { return false }
            renewRuntimeHeartbeatLocked(at: now)
            return true
        }
    }

    @discardableResult
    public func runtimeHeartbeatWatchdogTick() -> RuntimeHeartbeatWatchdogTickResult {
        lock.withLock {
            // Another check can have found it before, for example at a step of the pointer.
            if runtimeHeartbeatTripNotificationPending { return .tripped }
            guard runtimeHeartbeatExposureActive else { return .inactive }
            return runtimeHeartbeatIsFreshLocked(at: monotonicNowNanoseconds()) ? .healthy : .tripped
        }
    }

    func runtimeHeartbeatWatchdogIsTripped() -> Bool {
        lock.withLock { runtimeHeartbeatTripped }
    }

    @discardableResult
    func claimRuntimeHeartbeatWatchdogTrip() -> Bool {
        lock.withLock {
            defer { runtimeHeartbeatTripNotificationPending = false }
            return runtimeHeartbeatTripNotificationPending
        }
    }

    @discardableResult
    func recoverRuntimeHeartbeatAfterExplicitRestart() -> Bool {
        lock.withLock {
            guard started, hasPermission(), isAtRestLocked, acceptedSession == nil else { return false }
            startRuntimeHeartbeatLocked()
            return true
        }
    }

    /// Forgets an earlier trip and counts from now.
    func startRuntimeHeartbeatLocked() {
        runtimeHeartbeatTripped = false
        runtimeHeartbeatTripNotificationPending = false
        renewRuntimeHeartbeatLocked(at: monotonicNowNanoseconds())
    }

    func renewRuntimeHeartbeatLocked(at now: UInt64) {
        runtimeHeartbeatDeadlineNanoseconds = now.later(by: Self.heartbeatLimitNanoseconds)
    }

    /// Whether the runtime has reported in time. If it has not, this ends the session. Ask it only for an open session.
    func runtimeHeartbeatIsFreshLocked(at now: UInt64) -> Bool {
        if now < runtimeHeartbeatDeadlineNanoseconds { return true }
        runtimeHeartbeatTripped = true
        runtimeHeartbeatTripNotificationPending = true
        forceFailOpenLocked()
        return false
    }
}
