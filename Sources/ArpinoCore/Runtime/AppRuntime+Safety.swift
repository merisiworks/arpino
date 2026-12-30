import Foundation

// Start, pause, failures and the way back to Ready.
extension AppRuntime {
    // MARK: Start and pause

    public func start(environment: RuntimeEnvironment) {
        change {
            guard runtimeSnapshot.phase == .stopped else { return nil }
            self.environment = environment
            safetyKernel.start()
            return becomeReadyLocked(in: environment)
        }
    }

    /// A pause lets go of everything, in every state. So a second one asks macOS again for a release that it has not
    /// confirmed.
    public func setPaused(_ paused: Bool) {
        change {
            guard paused else {
                guard runtimeSnapshot.phase == .paused, let environment else { return nil }
                return becomeReadyLocked(in: environment)
            }
            safetyKernel.retryRelease()
            switch runtimeSnapshot.phase {
            case .ready, .modeOpen: return stopLocked(.paused)
            case .unavailable where releaseWarningIsShownLocked: return stopLocked(.paused)
            case .paused, .unavailable:
                // The status stays, but a Resume that has begun must not go on.
                safetyGeneration += 1
                return nil
            case .stopped, .quitting: return nil
            }
        }
    }

    public func prepareForTermination(completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void) {
        change {
            safetyGeneration += 1
            let hide = closeLocked()
            guard runtimeSnapshot.phase != .quitting else { return nil }
            runtimeSnapshot = RuntimeSnapshot(phase: .quitting)
            return FollowUp(hide: hide, status: prepareStatusLocked(.quitting))
        }
        safetyKernel.prepareForShutdown(completion: completion)
    }

    // MARK: Ready and stopped

    /// Ready, unless something is missing. Then the status says what.
    ///
    /// - Parameter status: Says why the last mode closed, if a button was still down at that time.
    func becomeReadyLocked(in environment: RuntimeEnvironment, _ status: RuntimeStatus = .ready) -> FollowUp {
        if safetyKernel.claimRuntimeHeartbeatWatchdogTrip() {
            return stopLocked(.unavailable(.runtimeHeartbeatStalled))
        }
        if let missing = missingRequirement(in: environment) { return stopLocked(.unavailable(missing)) }
        useKeysLocked(of: environment)
        runtimeSnapshot = RuntimeSnapshot(phase: .ready)
        return FollowUp(status: prepareStatusLocked(status))
    }

    /// Closes what is open and stops, for a pause or a failure. If the heartbeat has stopped, the status says that
    /// instead, because it is the more important reason.
    func stopLocked(_ wanted: RuntimeStatus) -> FollowUp {
        safetyGeneration += 1
        let hide = closeLocked()
        useKeysLocked(of: nil)
        let status = safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
            ? RuntimeStatus.unavailable(.runtimeHeartbeatStalled) : wanted
        runtimeSnapshot = RuntimeSnapshot(phase: status == .paused ? .paused : .unavailable)
        return FollowUp(hide: hide, status: prepareStatusLocked(status))
    }

    // MARK: Failures

    /// macOS took a permission or the keyboard tap away. False if Arpino had stopped before; it then keeps its reason.
    @discardableResult
    public func handleSafetyFailure(_ failure: RuntimeSafetyFailure) -> Bool {
        change { failLocked(failure, evenIfPaused: true) }
    }

    /// The stream of keys broke. The kernel then no longer trusts any key that it believes held.
    @discardableResult
    public func inputStreamDisconnected(failure: RuntimeSafetyFailure = .tapFailure) -> Bool {
        change {
            safetyKernel.inputStreamDisconnected()
            return failLocked(failure, evenIfPaused: false)
        }
    }

    private func failLocked(_ failure: RuntimeSafetyFailure, evenIfPaused: Bool) -> FollowUp? {
        let stops = switch runtimeSnapshot.phase {
        case .ready, .modeOpen: true
        case .paused: evenIfPaused
        case .unavailable: releaseWarningIsShownLocked
        case .stopped, .quitting: false
        }
        guard stops else {
            // Whatever waits for the state of before must still not go on.
            safetyGeneration += 1
            return nil
        }
        return stopLocked(.unavailable(failure.reason))
    }

    // MARK: Heartbeat

    /// Tells the kernel that the runtime still works. If that stops while a mode is open, the kernel lets go of the
    /// keyboard.
    @discardableResult
    public func renewSafetyHeartbeat() -> Bool {
        let isRunning = lock.withLock { runtimeSnapshot.phase != .stopped && runtimeSnapshot.phase != .quitting }
        // Outside the lock, so that a kernel that hangs here does not also hang everyone who asks the runtime.
        let isAlive = isRunning && safetyKernel.renewRuntimeHeartbeat()
        if !isAlive { runtimeHeartbeatWatchdogDidTrip() }
        return isAlive
    }

    public func runtimeHeartbeatWatchdogDidTrip() {
        change {
            switch runtimeSnapshot.phase {
            case .ready, .modeOpen, .paused:
                guard safetyKernel.claimRuntimeHeartbeatWatchdogTrip() else { return nil }
                return stopLocked(.unavailable(.runtimeHeartbeatStalled))
            case .stopped, .unavailable, .quitting: return nil
            }
        }
    }

    // MARK: Tokens

    /// The way back after a stop begins here: the app reads its permissions again and then calls `replaceEnvironment`
    /// with this token.
    public func issueExplicitRecoveryToken() -> RuntimeExplicitRecoveryToken {
        lock.withLock {
            safetyGeneration += 1
            return RuntimeExplicitRecoveryToken(safetyGeneration: safetyGeneration)
        }
    }

    public func issueInputStartToken() -> RuntimeInputStartToken? {
        lock.withLock {
            runtimeSnapshot.phase == .ready ? RuntimeInputStartToken(safetyGeneration: safetyGeneration) : nil
        }
    }

    public func permitsInputStart(_ token: RuntimeInputStartToken) -> Bool {
        performIfInputStartPermitted(token) {}
    }

    /// Starts the keyboard tap while nothing else can change the runtime. The action must not call the runtime.
    @discardableResult
    public func performIfInputStartPermitted(_ token: RuntimeInputStartToken, _ action: () -> Void) -> Bool {
        lock.withLock {
            guard runtimeSnapshot.phase == .ready, token.safetyGeneration == safetyGeneration else { return false }
            action()
            return true
        }
    }
}

private extension RuntimeSafetyFailure {
    var reason: RuntimeUnavailableReason {
        switch self {
        case .permissionLost: .permissionLost
        case .tapFailure: .tapFailure
        case .systemSessionUnavailable: .systemSessionUnavailable
        }
    }
}
