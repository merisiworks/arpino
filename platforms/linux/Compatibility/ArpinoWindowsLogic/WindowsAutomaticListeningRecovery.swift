import Foundation
import MerisiCore

// Port of MacAutomaticListeningRecovery.swift. The rule is platform-neutral
// (it imports only Foundation and Core), so it is copied unchanged except for
// three things: the type names, no main-actor isolation (every call is on the
// UI thread by convention, as for the rest of the assembly), and the
// "Pointer Actions choice" extension of `SafetyKernel`, which belongs to the
// Mac's per-launch opt-in and has no Windows counterpart.

/// What asked for listening to come back. None of these is a user action.
public enum WindowsAutomaticListeningRecoveryTrigger: Equatable, Sendable {
    /// Unlock, wake, reconnect or a protected context ending.
    case sessionResumed
    /// The runtime reported the keyboard hook lost or not installed.
    case hookFailed
    /// Something that blocked recovery has gone.
    case blockerCleared
}

/// The facts that decide whether listening may return without a user action.
public struct WindowsAutomaticListeningRecoveryFacts: Equatable, Sendable {
    public var userPauseRequested: Bool
    public var terminationStarted: Bool
    public var runtimePhase: RuntimePhase?
    public var lastUnavailableReason: RuntimeUnavailableReason?
    public var pointerCleanupLedgerIsEmpty: Bool
    public var heartbeatWatchdogTripped: Bool
    public var operationalAuthorityIsReady: Bool

    public init(
        userPauseRequested: Bool,
        terminationStarted: Bool,
        runtimePhase: RuntimePhase?,
        lastUnavailableReason: RuntimeUnavailableReason?,
        pointerCleanupLedgerIsEmpty: Bool,
        heartbeatWatchdogTripped: Bool,
        operationalAuthorityIsReady: Bool
    ) {
        self.userPauseRequested = userPauseRequested
        self.terminationStarted = terminationStarted
        self.runtimePhase = runtimePhase
        self.lastUnavailableReason = lastUnavailableReason
        self.pointerCleanupLedgerIsEmpty = pointerCleanupLedgerIsEmpty
        self.heartbeatWatchdogTripped = heartbeatWatchdogTripped
        self.operationalAuthorityIsReady = operationalAuthorityIsReady
    }

    /// Only a system interruption or a lost hook qualifies. A deliberate
    /// Pause, a possibly held button, a stalled runtime or a blocking context
    /// all wait for the person (or for the context to end).
    public var permitsRecovery: Bool {
        guard
            !userPauseRequested,
            !terminationStarted,
            runtimePhase == .unavailable,
            pointerCleanupLedgerIsEmpty,
            !heartbeatWatchdogTripped,
            operationalAuthorityIsReady
        else {
            return false
        }
        switch lastUnavailableReason {
        case .systemSessionUnavailable, .tapFailure:
            return true
        default:
            return false
        }
    }
}

/// A bounded retry ladder after an interruption. All entry points and every
/// scheduled step run on the UI thread.
public final class WindowsAutomaticListeningRecoveryCoordinator: @unchecked Sendable {
    /// Wake can precede the session becoming usable. An unlock that arrives
    /// later starts a new ladder, so this only has to cover settling time.
    public static let retryDelaysSeconds: [TimeInterval] = [0.5, 1, 2, 4, 8]
    /// A hook Windows keeps removing is a fault, not an interruption.
    public static let maximumHookRecoveries = 3
    public static let hookRecoveryWindowSeconds: TimeInterval = 60

    private let nowSeconds: () -> TimeInterval
    private let schedule: (TimeInterval, @escaping @Sendable () -> Void) -> Void
    private let facts: () -> WindowsAutomaticListeningRecoveryFacts
    private let attempt: () -> Bool
    /// The ladder has ended with listening still off, so only a person can
    /// start it again.
    public var onGaveUp: (() -> Void)?
    /// A new ladder has begun, so any earlier "gave up" no longer holds.
    public var onRestarted: (() -> Void)?
    private var ladderGeneration: UInt64 = 0
    private var hookRecoveryTimes: [TimeInterval] = []

    public init(
        nowSeconds: @escaping () -> TimeInterval,
        schedule: @escaping (TimeInterval, @escaping @Sendable () -> Void) -> Void,
        facts: @escaping () -> WindowsAutomaticListeningRecoveryFacts,
        attempt: @escaping () -> Bool
    ) {
        self.nowSeconds = nowSeconds
        self.schedule = schedule
        self.facts = facts
        self.attempt = attempt
    }

    public func trigger(_ trigger: WindowsAutomaticListeningRecoveryTrigger) {
        ladderGeneration &+= 1
        onRestarted?()
        scheduleStep(0, generation: ladderGeneration)
    }

    /// Any explicit user action supersedes a pending ladder.
    public func cancel() {
        ladderGeneration &+= 1
    }

    private func scheduleStep(_ index: Int, generation: UInt64) {
        guard Self.retryDelaysSeconds.indices.contains(index) else {
            // A session that is still away will trigger a new ladder when it returns.
            let current = facts()
            if current.runtimePhase == .unavailable,
               current.lastUnavailableReason == .tapFailure {
                onGaveUp?()
            }
            return
        }
        schedule(Self.retryDelaysSeconds[index]) { [weak self] in
            guard let self, generation == self.ladderGeneration else { return }
            let current = self.facts()
            if current.runtimePhase == .ready { return }
            if current.permitsRecovery {
                // Charged per attempt on the stop reason, so a wake signal
                // cannot retry a hook fault past its limit.
                if current.lastUnavailableReason == .tapFailure, !self.claimHookRecovery() {
                    self.onGaveUp?()
                    return
                }
                if self.attempt() { return }
            }
            self.scheduleStep(index + 1, generation: generation)
        }
    }

    private func claimHookRecovery() -> Bool {
        let now = nowSeconds()
        hookRecoveryTimes.removeAll { now - $0 >= Self.hookRecoveryWindowSeconds }
        guard hookRecoveryTimes.count < Self.maximumHookRecoveries else { return false }
        hookRecoveryTimes.append(now)
        return true
    }
}
