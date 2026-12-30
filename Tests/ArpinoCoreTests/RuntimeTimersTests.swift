import Foundation
import Testing
@testable import ArpinoCore

@Suite("The timers of the runtime")
struct RuntimeTimersTests {
    @Test("When work ends, its timers are cancelled, also one that is added later")
    func cancellableWork() {
        let timers = ManualTimers(), work = CancellableWork()
        work.add(timers.schedule(afterNanoseconds: 1) {})
        #expect(!work.isCancelled && timers.delays.count == 1)
        work.cancel()
        #expect(work.isCancelled && timers.delays.isEmpty)
        work.add(timers.schedule(afterNanoseconds: 1) {})
        #expect(timers.delays.isEmpty)
    }

    @Test("A deadline that has passed has no time left")
    func deadline() {
        let clock = Locked<UInt64>(100)
        let deadline = RuntimeDeadline(dueNanoseconds: 130) { clock.value }
        #expect(deadline.remainingNanoseconds() == 30)
        for now: UInt64 in [130, 131] {
            clock.value = now
            #expect(deadline.remainingNanoseconds() == 0)
        }
    }

    @Test("If the runtime goes away while Free Mode is open, no timer is left and the front app gets the keys again")
    func runtimeGoesAway() throws {
        var stage: RuntimeStage? = RuntimeStage()
        stage?.openFreeMode()
        let timers = try #require(stage?.timers), kernel = try #require(stage?.kernel)
        #expect(timers.pending == "limits 1")
        stage = nil
        #expect(timers.pending.isEmpty)
        #expect(kernel.observeInput(.down("S")).routing == .passThrough)
    }

    // MARK: Real timers

    @Test("A timer that is cancelled before its turn does not fire")
    func cancelledTimer() throws {
        let timers = DispatchTimers(), fired = Collector<String>(), busy = PausePoint()
        _ = timers.schedule(afterNanoseconds: 0) {
            busy.stop()
            fired.append("first")
        }
        try #require(busy.waitUntilReached())
        // This one is due now, but the first one still keeps the queue busy.
        timers.schedule(afterNanoseconds: 0) { fired.append("cancelled") }.cancel()
        _ = timers.schedule(afterNanoseconds: 0) { fired.append("last") }
        busy.resume()
        #expect(fired.waitForCount(2) && fired.values == ["first", "last"])
    }

    /// The time runs from the moment of the call. A clock that takes long to answer makes no timer late.
    @Test("A timer for a moment fires on time, however long it takes to set it")
    func slowClock() {
        let timers = DispatchTimers(), fired = Collector<String>()
        let deadline = RuntimeDeadline(dueNanoseconds: 50_000_000) {
            _ = DispatchSemaphore(value: 0).wait(timeout: .now() + .milliseconds(50))
            return 0
        }
        // When this returns, the 50 milliseconds are over.
        _ = timers.schedule(until: deadline) { fired.append("deadline") }
        _ = timers.schedule(afterNanoseconds: 40_000_000) { fired.append("wait") }
        #expect(fired.waitForCount(2) && fired.values == ["deadline", "wait"])
    }
}
