import Foundation

/// Numbers the frames of the overlay and knows which one counts now.
///
/// Every change of the overlay gets a higher number, also the one that hides it. So whatever comes late for an older
/// frame is recognized and ignored. The counter has its own lock, because the pointer's queue asks it right before an
/// event and must not wait for the runtime.
final class OverlayFrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: UInt64 = 0
    private var current: UInt64?

    /// The number for a new frame. The frame counts only after `makeCurrent`.
    func next() -> UInt64 {
        lock.withLock {
            latest += 1
            return latest
        }
    }

    func makeCurrent(_ number: UInt64) { lock.withLock { current = number } }

    func isCurrent(_ number: UInt64) -> Bool { lock.withLock { current == number } }

    /// From now on no frame counts. Returns the number that hides the overlay, or nil if there was no frame.
    func end() -> UInt64? {
        lock.withLock {
            guard current != nil else { return nil }
            current = nil
            latest += 1
            return latest
        }
    }
}
