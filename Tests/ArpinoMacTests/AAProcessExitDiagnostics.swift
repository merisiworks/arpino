import Foundation
import Testing

/// Keeps a stray stop of the main run loop from ending the test process.
///
/// To wake a wait for the next event, AppKit's event thread queues a block on the main run loop that stops it. A test
/// that waits for events in a nested run can finish that wait before the block runs; under load the block then stops
/// the top-level main run loop. In the app, `NSApplication.run` goes on after such a stop. In a SwiftPM test process
/// the top level is Swift's async main, which treats the stop as the end of the program and calls `exit(0)`: the
/// remaining tests never run and SwiftPM reports no failure.
///
/// This file's name sorts first among the integration tests, and a serial Swift Testing run takes them in source order,
/// so the test below installs the hold before the other tests of this target run.
enum TestProcessDiagnostics {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held = false

    /// Holds the main run loop, once per process.
    static func install() { _ = installation }

    /// Whether the hold is in place.
    static var isMainRunLoopHeld: Bool { lock.withLock { held } }

    private static let installation: Void = holdMainRunLoop()

    /// Holds the main run loop the way `NSApplication.run` does in the app: one run nested directly inside Swift's
    /// top-level run, entered again after a stop. It starts from the last observer to run before the top-level run
    /// waits, so nothing else is left waiting on it, and never inside a test's own nested run, which it would keep from
    /// returning.
    private static func holdMainRunLoop() {
        let observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max
        ) { observer, _ in
            guard mainRunLoopNesting() == 1 else { return }
            CFRunLoopObserverInvalidate(observer)
            keepMainRunLoopRunning()
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    /// The number of runs of the run loop on the calling thread's stack.
    private static func mainRunLoopNesting() -> Int {
        Thread.callStackSymbols.filter { $0.contains("CFRunLoopRunSpecific") }.count
    }

    private static func keepMainRunLoopRunning() {
        lock.withLock { held = true }
        while true {
            // The main run loop is never empty, so it is not expected to finish; if it does, Swift's own run takes
            // over.
            if CFRunLoopRunInMode(.defaultMode, 1.0e10, false) == .finished { return }
        }
    }
}

/// Installs the hold for every later test of this target. A SwiftPM run then stops the main run loop the way AppKit
/// does; without the hold, the process would end here.
@MainActor
@Test("A stray stop of the main run loop does not end the test run")
func strayMainRunLoopStopDoesNotEndTheRun() async throws {
    TestProcessDiagnostics.install()
    #if SWIFT_PACKAGE
    for _ in 0..<5_000 where !TestProcessDiagnostics.isMainRunLoopHeld {
        try await Task.sleep(nanoseconds: 1_000_000)
    }
    try #require(TestProcessDiagnostics.isMainRunLoopHeld)
    await withCheckedContinuation { stopped in
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            CFRunLoopStop(CFRunLoopGetMain())
            stopped.resume()
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    try await Task.sleep(nanoseconds: 1_000_000)
    #endif
}
