import CoreFoundation
import Foundation

/// Looks at the permission from the listener's own thread: often while something is open, and now and then otherwise
/// (see `MacSafetyPace`).
///
/// The timer belongs to the run loop of that thread, and only that thread changes it. The pace can change on any
/// thread, even while the kernel holds its lock. So a change of pace only leaves a block for the run loop.
final class MacActivationTapCapabilityTimer: @unchecked Sendable {
    static let engagedIntervalSeconds: CFTimeInterval = 0.1
    static let idleIntervalSeconds: CFTimeInterval = 2
    static let idleToleranceSeconds: CFTimeInterval = 0.5

    private let runLoop: CFRunLoop
    private let pace: MacSafetyPace
    private let handler: @Sendable () -> Void
    private let lock = NSLock()
    private var timer: CFRunLoopTimer?
    private var timerIsEngaged: Bool?
    private var removed = false
    private var following: MacCancellation?

    init(runLoop: CFRunLoop, pace: MacSafetyPace, handler: @escaping @Sendable () -> Void) {
        self.runLoop = runLoop
        self.pace = pace
        self.handler = handler
    }

    /// Nil when no timer runs.
    var installedIntervalSeconds: CFTimeInterval? {
        lock.withLock { timer.map(CFRunLoopTimerGetInterval) }
    }

    /// Call it on the thread of the run loop, once.
    func install() {
        reschedule()
        let following = pace.follow { [weak self] in
            guard let self else { return }
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                self?.reschedule()
            }
            CFRunLoopWakeUp(runLoop)
        }
        lock.withLock { self.following = following }
        // The pace can have changed before anyone followed it.
        reschedule()
    }

    /// Call it on the thread of the run loop.
    func remove() {
        let (timer, following): (CFRunLoopTimer?, MacCancellation?) = lock.withLock {
            removed = true
            defer { self.timer = nil; self.following = nil }
            return (self.timer, self.following)
        }
        following?.cancel()
        if let timer { CFRunLoopRemoveTimer(runLoop, timer, .commonModes) }
    }

    /// Replaces the timer if the pace has changed.
    private func reschedule() {
        let engaged = pace.isEngaged
        let replaced: CFRunLoopTimer? = lock.withLock {
            guard !removed, timerIsEngaged != engaged else { return nil }
            let interval = engaged ? Self.engagedIntervalSeconds : Self.idleIntervalSeconds
            // When something opens, the first look is at once.
            let delay = engaged && timerIsEngaged != nil ? 0 : interval
            let handler = handler
            let replacement = CFRunLoopTimerCreateWithHandler(
                nil, CFAbsoluteTimeGetCurrent() + delay, interval, 0, 0) { _ in handler() }
            if !engaged, let replacement {
                CFRunLoopTimerSetTolerance(replacement, Self.idleToleranceSeconds)
            }
            let old = timer
            timer = replacement
            timerIsEngaged = engaged
            if let replacement { CFRunLoopAddTimer(runLoop, replacement, .commonModes) }
            return old
        }
        if let replaced { CFRunLoopRemoveTimer(runLoop, replaced, .commonModes) }
    }
}
