import CArpinoLinux
import Foundation
import Glibc

/// The main thread's loop: Wayland, D-Bus, file watching, signals and work
/// posted from other threads. It sleeps until one of them has something.
public final class LinuxUIThread: @unchecked Sendable {
    /// Something with descriptors to wait on. All closures run on this thread.
    public struct Source {
        /// Descriptors with their poll events, and the next deadline on
        /// CLOCK_MONOTONIC in microseconds (`.max`: none).
        public var wait: () -> (descriptors: [(Int32, Int16)], deadline: UInt64)
        /// Handles what is ready. False: the source is broken.
        public var process: () -> Bool
        public var onBroken: () -> Void

        public init(
            wait: @escaping () -> (descriptors: [(Int32, Int16)], deadline: UInt64),
            process: @escaping () -> Bool, onBroken: @escaping () -> Void
        ) {
            self.wait = wait
            self.process = process
            self.onBroken = onBroken
        }
    }

    private let wake = LinuxWakeUp()
    private let lock = NSLock()
    private var work: [@Sendable () -> Void] = []
    private var exitCode: Int32?
    private var sources: [Source] = []
    /// Times the loop has woken, for the idle check.
    public private(set) var wakeUps = 0

    public init() {}

    /// Runs `body` on the UI thread, after everything posted before it.
    @discardableResult
    public func post(_ body: @escaping @Sendable () -> Void) -> Bool {
        lock.withLock { work.append(body) }
        wake.signal()
        return true
    }

    public func quit(exitCode: Int32) {
        lock.withLock { if self.exitCode == nil { self.exitCode = exitCode } }
        wake.signal()
    }

    /// Before `run`, or on the UI thread.
    public func add(_ source: Source) { sources.append(source) }

    public func run() -> Int32 {
        while true {
            wakeUps += 1
            // Sources first: Wayland has requests of its own to send.
            for index in sources.indices.reversed() where !sources[index].process() {
                let broken = sources.remove(at: index)
                broken.onBroken()
            }
            while let body = lock.withLock({ work.isEmpty ? nil : work.removeFirst() }) { body() }
            if let code = lock.withLock({ exitCode }) { return code }

            var descriptors = [pollfd(fd: wake.descriptor, events: Int16(POLLIN), revents: 0)]
            var deadline = UInt64.max
            for source in sources {
                let wait = source.wait()
                deadline = min(deadline, wait.deadline)
                descriptors += wait.descriptors.map { pollfd(fd: $0.0, events: $0.1, revents: 0) }
            }
            var timeout: Int32 = -1
            if deadline != .max {
                let now = nowNanoseconds() / 1000
                timeout = deadline <= now ? 0 : Int32(min((deadline - now) / 1000 + 1, 60_000))
            }
            _ = poll(&descriptors, nfds_t(descriptors.count), timeout)
            wake.clear()
        }
    }
}
