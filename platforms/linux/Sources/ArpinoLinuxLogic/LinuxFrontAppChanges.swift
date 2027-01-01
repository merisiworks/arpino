import ArpinoWindowsLogic
import Foundation

/// A click can raise its target. With focus-follows-mouse, even a move can.
/// KWin remembers the window at the destination before the action. It returns
/// just the question number when that window gains focus. An unrelated window
/// appearing at the same point must still cancel a waiting click.
final class LinuxFrontAppChanges: @unchecked Sendable {
    /// A busy app may take several tenths of a second to come forward.
    static let maximumDelay: UInt64 = 1_000_000_000

    private let now: @Sendable () -> UInt64
    let target: @Sendable (WindowsPhysicalPixel) -> Int32?
    private let lock = NSLock()
    private var last: (number: Int32, time: UInt64)?

    init(now: @escaping @Sendable () -> UInt64, target: @escaping @Sendable (WindowsPhysicalPixel) -> Int32?) {
        self.now = now
        self.target = target
    }

    /// KWin can report focus before the device write returns. Arm the
    /// exception just before sending, without holding the lock during I/O.
    func submitting(_ number: Int32?, _ write: () -> Bool) -> Bool {
        let time = now()
        lock.withLock { last = number.map { ($0, time) } }
        if write() { return true }
        lock.withLock { if last?.number == number { last = nil } }
        return false
    }

    /// Only the very next change can be a consequence of that action.
    func isOwn(_ number: Int32) -> Bool {
        let time = now()
        return lock.withLock {
            defer { last = nil }
            guard number > 0, let last, number == last.number, time >= last.time else { return false }
            return time - last.time <= Self.maximumDelay
        }
    }
}
