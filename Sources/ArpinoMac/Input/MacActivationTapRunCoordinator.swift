import CoreFoundation
import Foundation
import ArpinoCore

/// Keeps the runs of the keyboard listener apart. There is at most one, and it counts until its thread has ended. A
/// start that comes while the last run is stopping waits for that end.
final class MacActivationTapRunCoordinator: @unchecked Sendable {
    struct ReservedRun: Equatable {
        let id: UInt64
        let inputStartToken: RuntimeInputStartToken
    }

    enum StartRequest: Equatable {
        case begin(ReservedRun)
        case deferredUntilStopCompletes
        case alreadyRunning
    }

    struct FinishResult: Equatable {
        /// False if the run failed, which was told already, or if another run follows.
        let shouldPublishStopped: Bool
        let replacementRun: ReservedRun?
    }

    /// What a stop needs to end a run.
    struct NativeTap {
        let tap: CFMachPort
        let runLoop: CFRunLoop
    }

    private struct ActiveRun {
        let reservation: ReservedRun
        var native: NativeTap?
        /// macOS runs its event tap.
        var isListening = false
        var isStopping = false
        var hasFailed = false

        var id: UInt64 { reservation.id }
    }

    private let lock = NSLock()
    private var lastRunID: UInt64 = 0
    private var activeRun: ActiveRun?
    /// A start that waits for the end of the active run.
    private var deferredStart: RuntimeInputStartToken?

    // MARK: Start

    func requestStart(inputStartToken: RuntimeInputStartToken) -> StartRequest {
        lock.withLock {
            guard let activeRun else { return .begin(reserveLocked(inputStartToken)) }
            guard activeRun.isStopping else { return .alreadyRunning }
            deferredStart = inputStartToken
            return .deferredUntilStopCompletes
        }
    }

    private func reserveLocked(_ token: RuntimeInputStartToken) -> ReservedRun {
        lastRunID &+= 1
        let run = ReservedRun(id: lastRunID, inputStartToken: token)
        activeRun = ActiveRun(reservation: run)
        deferredStart = nil
        return run
    }

    func cancelDeferredRestart(inputStartToken: RuntimeInputStartToken) {
        lock.withLock {
            if deferredStart == inputStartToken { deferredStart = nil }
        }
    }

    /// Whether the run may still get its thread. False once a stop has begun.
    func isWanted(_ runID: UInt64) -> Bool {
        lock.withLock { isWantedLocked(runID) }
    }

    private func isWantedLocked(_ runID: UInt64) -> Bool {
        guard let activeRun else { return false }
        return activeRun.id == runID && !activeRun.isStopping
    }

    /// Keeps the event tap of the run for a stop. False once a stop has begun.
    func install(tap: CFMachPort, runLoop: CFRunLoop, for runID: UInt64) -> Bool {
        lock.withLock {
            guard isWantedLocked(runID) else { return false }
            activeRun?.native = NativeTap(tap: tap, runLoop: runLoop)
            return true
        }
    }

    /// Calls `enable`, unless the run has begun to stop or has failed. If that returns true, the run listens. A stop
    /// from another thread waits meanwhile, so it cannot come between the two.
    func activate(_ runID: UInt64, enable: () -> Bool) -> Bool {
        lock.withLock {
            guard isWantedLocked(runID), activeRun?.hasFailed == false, enable() else { return false }
            activeRun?.isListening = true
            return true
        }
    }

    // MARK: State and end

    func listeningRunID() -> UInt64? {
        lock.withLock {
            guard let activeRun, activeRun.isListening, !activeRun.isStopping, !activeRun.hasFailed
            else { return nil }
            return activeRun.id
        }
    }

    /// Begins to stop the run, and takes back a start that waits.
    ///
    /// As soon as the event tap is off, macOS tells the thread of the run. That thread then ends and closes the tap.
    /// But it must wait for the end of `turnOff`: if the tap closes in the middle of that call, macOS crashes Arpino.
    /// If the run loop of the thread has not begun yet, the message waits, while `CFRunLoopStop` would do nothing.
    ///
    /// - Returns: The run loop of the thread. Nil if there is none, or if the thread has closed its tap.
    func requestStop(turnOff: (CFMachPort) -> Void) -> CFRunLoop? {
        lock.withLock {
            deferredStart = nil
            activeRun?.isStopping = true
            guard let native = activeRun?.native else { return nil }
            turnOff(native.tap)
            return native.runLoop
        }
    }

    /// The thread of the run is about to close its event tap. After this, no stop gets the tap any more.
    func removeTap(of runID: UInt64) {
        lock.withLock {
            if activeRun?.id == runID { activeRun?.native = nil }
        }
    }

    /// True once for each run, and never after its stop has begun.
    func claimFailure(for runID: UInt64) -> Bool {
        lock.withLock {
            guard isWantedLocked(runID), activeRun?.hasFailed == false else { return false }
            activeRun?.hasFailed = true
            return true
        }
    }

    /// The thread of the run has ended, or it never gets one. Nil if the run is not the active one.
    func finish(_ runID: UInt64) -> FinishResult? {
        lock.withLock {
            guard let ended = activeRun, ended.id == runID else { return nil }
            activeRun = nil
            let next = deferredStart.map(reserveLocked)
            return FinishResult(shouldPublishStopped: !ended.hasFailed && next == nil, replacementRun: next)
        }
    }
}
