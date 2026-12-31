import Foundation

/// What became of one write to a device of Arpino's own.
public enum LinuxSubmission: Equatable, Sendable {
    case sent
    /// Arpino may not act any more. Nothing went out.
    case refused
    case failed
}

/// Whether Arpino may press, move, scroll or send a key down right now, and
/// the one place where it does.
///
/// Every such write passes `submit`: it is checked against the run it was
/// planned in, noted as the one writer there is, and written. `revoke` ends the
/// run first and then waits until that writer is done. If it does not finish,
/// its device is removed instead, which the write cannot outlive. So when a
/// `revoke` returns `.complete`, whoever called it, whatever had been let
/// through is out and nothing can follow.
///
/// Only a kernel that hangs both in the write and in the removal can take
/// longer than anyone should wait. Then `revoke` says `.pending`: that write may
/// still come out. The removal goes on, `onPending` tells the person, whoever
/// has to report the end uses `whenComplete`, and until then the gate does not
/// open again.
///
/// All of it works from any thread, and several at once wait for the same end.
/// Everything that ends Arpino's right to act calls it before any other step:
/// the emergency keys, both watchdogs, lock and sleep, a lost keyboard, Pause.
/// Only a new start of listening (Resume is one) opens the gate again. Letting
/// go is always allowed and never asks here.
public final class LinuxOutputGate: @unchecked Sendable {
    /// Removes the device that is being written to. Returns once it is gone,
    /// however long that takes.
    public typealias Remove = @Sendable () -> Void
    public enum Ending: Sendable { case complete, pending }
    private final class Writer: @unchecked Sendable {
        let remove: Remove
        /// Its device is being removed. Under the lock of the gate.
        var isRetiring = false
        init(_ remove: @escaping Remove) { self.remove = remove }
    }

    /// How long anyone waits for a write that is under way. None blocks, so
    /// one that takes longer hangs, and the run has to end.
    private let patience: TimeInterval
    /// And how long for the removal after that.
    private let removalPatience: TimeInterval
    /// Must not block, nor call the gate.
    private let onPending: @Sendable (Bool) -> Void

    /// Held for a few instructions only, never during a write or a removal.
    private let changed = NSCondition()
    private var isOpenNow = false
    private var count: UInt64 = 1
    private var writer: Writer?
    /// Somebody was told that the end is not complete.
    private var isPending = false
    private var waiting: [@Sendable () -> Void] = []

    /// - Parameter onPending: a stop is not complete although nobody waits for it
    ///   any longer (true), or now is (false).
    public init(
        patience: TimeInterval = 0.05, removalPatience: TimeInterval = LinuxRescue.patience,
        onPending: @escaping @Sendable (Bool) -> Void = { _ in }
    ) {
        (self.patience, self.removalPatience, self.onPending) = (patience, removalPatience, onPending)
    }

    public var isOpen: Bool { changed.withLock { isOpenNow } }

    /// Changes at every revocation. What was planned under one epoch may not
    /// be finished under another.
    public var epoch: UInt64 { changed.withLock { count } }

    public func permits(_ epoch: UInt64) -> Bool { changed.withLock { isOpenNow && count == epoch } }

    /// - Parameter write: one write that does not block.
    public func submit(
        plannedIn epoch: UInt64, removing remove: @escaping Remove, _ write: () -> Bool
    ) -> LinuxSubmission {
        let mine = Writer(remove)
        let refusal = changed.withLock { () -> LinuxSubmission? in
            let end = Date(timeIntervalSinceNow: patience)
            while isOpenNow, count == epoch, writer != nil, changed.wait(until: end) {}
            guard isOpenNow, count == epoch else { return .refused }
            guard writer == nil else { return .failed }
            writer = mine
            return nil
        }
        if let refusal { return refusal }
        defer { finish(mine) }
        return write() ? .sent : .failed
    }

    /// The write came back, or its device is gone. Whichever is first.
    private func finish(_ done: Writer) {
        let told = changed.withLock { () -> [@Sendable () -> Void] in
            guard writer === done else { return [] }
            writer = nil
            changed.broadcast()
            if isPending { isPending = false; onPending(false) }
            defer { waiting = [] }
            return waiting
        }
        for tell in told { tell() }
    }

    /// The same for a key. Letting it go never asks.
    public func submit(
        _ key: LinuxKeyEmission, plannedIn epoch: UInt64, removing remove: @escaping Remove,
        _ write: () -> Bool
    ) -> LinuxSubmission {
        guard key.isDown else { return write() ? .sent : .failed }
        return submit(plannedIn: epoch, removing: remove, write)
    }

    // MARK: Ending

    /// Nothing new gets through from now on. Returns at once, whatever is still
    /// under way, so `settle` has to follow.
    /// - Parameter ending: only if this is still the epoch. The late end of an
    ///   old run cannot stop a newer one, nor wait for it.
    /// - Returns: false when it was another epoch.
    @discardableResult
    public func close(ending epoch: UInt64? = nil) -> Bool {
        changed.withLock {
            if let epoch, epoch != count { return false }
            isOpenNow = false
            count &+= 1
            changed.broadcast()
            return true
        }
    }

    @discardableResult
    public func revoke(ending epoch: UInt64? = nil) -> Ending {
        close(ending: epoch) ? settle() : .complete
    }

    /// After `close`: waits until what had been let through is out or cannot
    /// come out any more, but not for ever.
    @discardableResult
    public func settle() -> Ending {
        changed.lock()
        defer { changed.unlock() }
        guard !isOpenNow, let last = writer else { return .complete }
        var end = Date(timeIntervalSinceNow: patience)
        while writer === last, !last.isRetiring, changed.wait(until: end) {}
        if writer === last, !last.isRetiring {
            last.isRetiring = true
            changed.broadcast()
            LinuxRescue.apart { [self] in
                last.remove()
                finish(last)
            }
        }
        end = Date(timeIntervalSinceNow: removalPatience)
        while writer === last, changed.wait(until: end) {}
        guard writer === last else { return .complete }
        if !isPending { isPending = true; onPending(true) }
        return .pending
    }

    /// Runs `body` when nothing that was let through before can come out any
    /// more: now, or on whatever thread finds that out.
    public func whenComplete(_ body: @escaping @Sendable () -> Void) {
        let isComplete = changed.withLock {
            if !isOpenNow, writer != nil { waiting.append(body); return false }
            return true
        }
        if isComplete { body() }
    }

    /// Opens the gate for a start that began at `epoch`. False when something
    /// was revoked since: that must not be undone by a start already on its
    /// way. Nor does it open while a write of an earlier run is not over.
    @discardableResult
    public func authorise(startedAt epoch: UInt64) -> Bool {
        changed.withLock {
            guard count == epoch, writer == nil else { return false }
            isOpenNow = true
            return true
        }
    }
}
