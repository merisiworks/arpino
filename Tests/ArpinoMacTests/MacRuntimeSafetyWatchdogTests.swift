import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// The watchdog, with its real timer: a stuck main thread ends the session, and a busy one does not.

private let stalled = RuntimeStatus.unavailable(.runtimeHeartbeatStalled)

/// A runtime with the app's own kernel, a clock that the test moves, and a watchdog that has started.
private struct WatchedApp {
    let pace = MacSafetyPace()
    let mac: AppKernel
    let app: ReadyRuntime
    let watchdog: MacRuntimeSafetyWatchdog

    init() {
        mac = AppKernel(pace: pace)
        app = ReadyRuntime(kernel: mac.kernel)
        watchdog = MacRuntimeSafetyWatchdog(runtime: app.runtime, safetyKernel: mac.kernel, pace: pace)
        watchdog.start()
    }

    var isTripped: Bool { mac.kernel.runtimeHeartbeatWatchdogIsTripped() }

    func passTheTimeLimit() {
        mac.clock.update { $0 += SafetyKernel.heartbeatLimitNanoseconds }
    }
}

/// Keeps the main thread busy until the test ends or lets it go.
private func blockTheMainThread() throws -> PausePoint {
    let stuck = PausePoint()
    DispatchQueue.main.async { stuck.stop() }
    try #require(stuck.waitUntilReached())
    return stuck
}

@Test("A stuck main thread does not keep a button down, and the runtime hears of it at once")
func stuckMainThreadDoesNotKeepAButtonDown() throws {
    let watched = WatchedApp()
    defer { watched.watchdog.stop() }
    let (mac, app) = (watched.mac, watched.app)
    let session = try mac.session()
    let owner = try session.pickUp()
    let stuck = try blockTheMainThread()
    defer { stuck.resume() }

    watched.passTheTimeLimit()
    #expect(eventually { mac.mouse.types == [.leftMouseDown, .leftMouseUp] })
    #expect(mac.everyButtonIsUp())
    #expect(watched.isTripped && !watched.pace.isEngaged)
    #expect(eventually { app.statuses.value.last == stalled })
    #expect(app.phase == .unavailable)

    stuck.resume()
    // A later heartbeat alone starts nothing again.
    #expect(!app.runtime.renewSafetyHeartbeat())
    #expect(try session.drag(.release(owner: owner)).outcome == .rejected(.invalidRequest))
    #expect(mac.mouse.types == [.leftMouseDown, .leftMouseUp])
}

/// The keys behind a click belong to the next grid. And a click waits for its frame, which only the main thread shows.
@Test("A stuck main thread does not keep the keys behind a click that waits")
func stuckMainThreadDoesNotKeepKeys() throws {
    let stage = RuntimeStage()
    let watchdog = MacRuntimeSafetyWatchdog(
        runtime: stage.runtime, safetyKernel: stage.kernel, pace: MacSafetyPace())
    defer { watchdog.stop() }
    stage.openGrid()
    stage.tap("B")
    stage.holdFrames()
    let stuck = try blockTheMainThread()
    defer { stuck.resume() }
    watchdog.start()
    stage.tap("A", "Y", "H", "A")
    #expect(stage.press("Y") == .consume && stage.release("Y") == .consume)

    stage.clock.value += SafetyKernel.heartbeatLimitNanoseconds
    #expect(eventually { stage.status == stalled })
    #expect(stage.press("H") == .passThrough && stage.release("H") == .passThrough)
    #expect(stage.pointer.events.isEmpty)
}

/// The kernel can notice the late heartbeat first, for example at the next step of a drag.
@Test("The runtime hears at once of a stall that another check found")
func stallThatTheKernelFound() throws {
    let watched = WatchedApp()
    defer { watched.watchdog.stop() }
    _ = try watched.mac.session()
    let stuck = try blockTheMainThread()
    defer { stuck.resume() }
    watched.passTheTimeLimit()
    let start = ContinuousClock.now
    #expect(watched.mac.kernel.runtimeHeartbeatWatchdogTick() != .healthy)
    #expect(eventually { watched.app.statuses.value.last == stalled })
    // Without the check at the change of pace, this would take two seconds.
    #expect(ContinuousClock.now - start < .seconds(1.5))
}

@Test("If the watchdog stays at its slow pace by mistake, the next heartbeat comes too late, and the mode closes")
func slowPaceIsLongerThanTheLimit() {
    #expect(MacRuntimeSafetyWatchdog.idleIntervalNanoseconds > SafetyKernel.heartbeatLimitNanoseconds)
}

@Test("Without a session the time limit does not count, and a new session has all of it")
func timeLimitCountsOnlyDuringASession() throws {
    let watched = WatchedApp()
    defer { watched.watchdog.stop() }
    watched.passTheTimeLimit()
    watched.passTheTimeLimit()
    #expect(!watched.isTripped)
    _ = try watched.mac.session()
    Thread.sleep(forTimeInterval: 0.2)
    #expect(!watched.isTripped)
}

/// An open menu and the drag of a window run a loop of their own on the main thread. Work of the main queue can then
/// wait for a long time, so a heartbeat from that queue would stop.
@Test("The session stays open while the main thread runs a loop of its own",
      arguments: [("ArpinoTestLoop", true), (RunLoop.Mode.eventTracking.rawValue, true), ("ArpinoTestLoop", false)])
func sessionStaysOpenInANestedLoop(mode: String, insideMainQueueWork: Bool) throws {
    let finished = Collector<Bool>()
    let work: @Sendable () -> Void = {
        defer { finished.append(true) }
        // The clock runs twice as fast, so 0.6 seconds are longer than the limit.
        let kernel = SafetyKernel.withoutOutput(now: { 2 * MacContinuousClock.system.nowNanoseconds() })
        let app = ReadyRuntime(kernel: kernel)
        let watchdog = MacRuntimeSafetyWatchdog(runtime: app.runtime, safetyKernel: kernel, pace: MacSafetyPace())
        defer { watchdog.stop() }
        watchdog.start()
        kernel.setKeyMap(.testing())
        guard (try? kernel.open(.grid)) != nil else {
            Issue.record("The kernel opened no session")
            return
        }
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(rawValue: mode as CFString))
        let keepsTheLoopAlive = Timer(timeInterval: 0.02, repeats: true) { _ in }
        RunLoop.main.add(keepsTheLoopAlive, forMode: RunLoop.Mode(mode))
        CFRunLoopRunInMode(CFRunLoopMode(rawValue: mode as CFString), 0.6, false)
        keepsTheLoopAlive.invalidate()
        #expect(!kernel.runtimeHeartbeatWatchdogIsTripped())
        #expect(app.phase == .ready)
        #expect(kernel.hasOpenMode())
    }
    if insideMainQueueWork {
        DispatchQueue.main.async(execute: work)
    } else {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, work)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    #expect(try finished.first())
}

@Test("Stopping the watchdog does not wait for a stuck main thread")
func stopDoesNotWaitForAStuckMainThread() throws {
    let watched = WatchedApp()
    let stuck = try blockTheMainThread()
    defer { stuck.resume() }
    #expect(onAnotherThread { watched.watchdog.stop() }.waitForCount(1))
}
