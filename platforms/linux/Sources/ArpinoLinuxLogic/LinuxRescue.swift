import Foundation

/// Everything one run of listening holds (its keyboards, its own keyboard, its
/// own mouse), and how to take it all away when a thread is stuck and cannot
/// let go by itself.
///
/// A run has its own, with the exact devices it opened or made, so however
/// late this fires it cannot reach what a later run holds. Each device is cut
/// on a thread of its own, so a slow one does not delay the others. The lock
/// covers only the list: nothing that is stuck can hold it.
public final class LinuxRescue: @unchecked Sendable {
    /// How long `fire` waits for the devices. The kernel normally needs a few
    /// milliseconds; if it needs longer the cuts go on by themselves.
    public static let patience: TimeInterval = 0.3

    private let first: @Sendable () -> Void
    private let lock = NSLock()
    private var cuts: [@Sendable () -> Void] = []
    private var fired = false
    private let underWay = DispatchGroup()

    /// - Parameter first: runs at the start of `fire`: stops output and any
    ///   further taking.
    public init(first: @escaping @Sendable () -> Void = {}) { self.first = first }

    /// Adds something to take away; `cut` may be called more than once. After
    /// `fire` it is taken away at once: what comes too late finds its device gone.
    public func add(_ cut: @escaping @Sendable () -> Void) {
        let isLate = lock.withLock {
            if !fired { cuts.append(cut) }
            return fired
        }
        if isLate { cut() }
    }

    /// Any thread. When it returns everything is let go, unless the kernel
    /// itself takes longer than `patience` over it.
    public func fire() {
        let all = lock.withLock { () -> [@Sendable () -> Void]? in
            guard !fired else { return nil }
            fired = true
            defer { cuts = [] }
            underWay.enter()
            return cuts
        }
        if let all {
            first()
            for cut in all { Self.apart(cut, in: underWay) }
            underWay.leave()
        }
        _ = underWay.wait(timeout: .now() + Self.patience)
    }

    /// Runs one cut on a thread of its own and waits, but not for ever. False
    /// when it was not done by then.
    public static func bounded(_ cut: @escaping @Sendable () -> Void) -> Bool {
        let done = DispatchGroup()
        apart(cut, in: done)
        return done.wait(timeout: .now() + patience) == .success
    }

    static func apart(_ cut: @escaping @Sendable () -> Void, in group: DispatchGroup? = nil) {
        group?.enter()
        let thread = Thread {
            Thread.current.name = "arpino.rescue"
            cut()
            group?.leave()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }
}
