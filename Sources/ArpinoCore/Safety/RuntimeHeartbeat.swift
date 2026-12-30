/// What the platform's watchdog asks of the kernel.
public protocol RuntimeHeartbeatChecking: AnyObject, Sendable {
    /// Ends the open session if the runtime has not reported in time.
    @discardableResult
    func runtimeHeartbeatWatchdogTick() -> RuntimeHeartbeatWatchdogTickResult
}

public enum RuntimeHeartbeatWatchdogTickResult: Equatable, Sendable {
    /// No session is open, so nothing is checked.
    case inactive
    case healthy
    /// The session has ended, because the runtime was silent. This is the answer until the runtime has heard of it.
    case tripped
}
