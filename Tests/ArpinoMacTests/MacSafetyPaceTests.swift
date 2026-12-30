import Foundation
import Testing

@testable import ArpinoMac

// The pace of the repeating safety checks: full while a session is open, slow the rest of the time.

@Test("A new pace is at full speed, and its followers hear only of real changes")
func paceTellsItsFollowersOfRealChanges() {
    let pace = MacSafetyPace()
    #expect(pace.isEngaged)
    let changes = Locked(0)
    let following = pace.follow { changes.increment() }

    pace.set(true)
    #expect(changes.value == 0)
    pace.set(false)
    #expect(!pace.isEngaged)
    #expect(changes.value == 1)
    pace.set(false)
    #expect(changes.value == 1)
    pace.set(true)
    #expect(pace.isEngaged)
    #expect(changes.value == 2)

    following.cancel()
    pace.set(false)
    #expect(changes.value == 2)
    following.cancel()
}

@Test("A check looks at once when a session opens, on its own queue, and then as often as the pace says")
func checkFollowsThePace() {
    let pace = MacSafetyPace()
    pace.set(false)
    let queue = DispatchQueue(label: "check"), isOnTheQueue = DispatchSpecificKey<Bool>()
    queue.setSpecific(key: isOnTheQueue, value: true)
    let checks = Collector<Bool>()
    let hour = 3_600_000_000_000
    let timer = MacPacedTimer(queue: queue, pace: pace, interval: 10_000_000, idleInterval: hour) {
        checks.append(DispatchQueue.getSpecific(key: isOnTheQueue) == true)
    }
    /// How many checks run in the next 50 milliseconds. One can be on its way already.
    func more() -> Int {
        let count = checks.values.count
        Thread.sleep(forTimeInterval: 0.05)
        return checks.values.count - count
    }
    timer.start()
    #expect(more() == 0)

    // The caller may hold the kernel's lock, so no check may run on its thread.
    pace.set(true)
    #expect(checks.waitForCount(3) && !checks.values.contains(false))
    pace.set(false)
    #expect(more() <= 1)

    timer.cancel()
    pace.set(true)
    #expect(more() <= 1)
}

@Test("The permission check on the tap's thread follows the pace on that thread's own run loop")
func tapPermissionCheckFollowsThePace() throws {
    let pace = MacSafetyPace()
    pace.set(false)
    let checks = Locked(0)
    let idleInterval = Locked<CFTimeInterval?>(nil), engagedInterval = Locked<CFTimeInterval?>(nil)
    let idleChecks = Locked(-1), checksAfterTheEnd = Locked(-1)
    let ended = onAnotherThread { () -> CFTimeInterval? in
        let timer = MacActivationTapCapabilityTimer(runLoop: CFRunLoopGetCurrent(), pace: pace) { checks.increment() }
        timer.install()
        idleInterval.value = timer.installedIntervalSeconds
        CFRunLoopRunInMode(.defaultMode, 0.35, false)
        idleChecks.value = checks.value

        // A session opens on another thread, and this run loop changes its timer.
        DispatchQueue.global().async { pace.set(true) }
        let deadline = Date().addingTimeInterval(10)
        while checks.value < 3, Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.05, false) }
        engagedInterval.value = timer.installedIntervalSeconds

        timer.remove()
        let checksAtTheEnd = checks.value
        pace.set(false)
        CFRunLoopRunInMode(.defaultMode, 0.25, false)
        checksAfterTheEnd.value = checks.value - checksAtTheEnd
        return timer.installedIntervalSeconds
    }
    #expect(try ended.first() == nil)
    #expect(idleInterval.value == MacActivationTapCapabilityTimer.idleIntervalSeconds)
    #expect(idleChecks.value == 0)
    #expect(engagedInterval.value == MacActivationTapCapabilityTimer.engagedIntervalSeconds)
    #expect(checks.value >= 3)
    #expect(checksAfterTheEnd.value == 0)
}
