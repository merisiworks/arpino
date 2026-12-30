import CoreFoundation
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// The thread of a run ends some time after its stop. A new run waits for that, so that there is never more than one
// event tap.

private typealias Runs = MacActivationTapRunCoordinator

private func inputStartToken() throws -> RuntimeInputStartToken {
    try #require(ReadyRuntime(kernel: CountingKernel()).runtime.issueInputStartToken())
}

private extension MacActivationTapRunCoordinator {
    /// The run of a start that need not wait.
    func begin(_ token: RuntimeInputStartToken) throws -> ReservedRun {
        guard case .begin(let run) = requestStart(inputStartToken: token) else { throw NothingArrived() }
        return run
    }

    /// - Returns: The event taps that this stop turns off.
    @discardableResult
    func stop() -> [CFMachPort] {
        var taps: [CFMachPort] = []
        let runLoop = requestStop { taps.append($0) }
        #expect((runLoop == nil) == taps.isEmpty)
        return taps
    }

    /// The thread of the run has its event tap. For this class, that is a port like any other.
    func installTap(of run: ReservedRun) throws -> CFMachPort {
        let tap = try #require(CFMachPortCreate(nil, nil, nil, nil))
        #expect(install(tap: tap, runLoop: CFRunLoopGetMain(), for: run.id))
        return tap
    }
}

@Test("A start while the last run ends waits for that end")
func startWaitsForTheLastRun() throws {
    let runs = Runs(), token = try inputStartToken()
    let first = try runs.begin(token)
    #expect(runs.requestStart(inputStartToken: token) == .alreadyRunning)
    #expect(runs.activate(first.id, enable: { true }))
    #expect(runs.listeningRunID() == first.id)

    runs.stop()
    #expect(runs.listeningRunID() == nil)
    #expect(!runs.activate(first.id, enable: {
        Issue.record("enabled after its stop")
        return true
    }))
    #expect(runs.requestStart(inputStartToken: token) == .deferredUntilStopCompletes)

    let end = try #require(runs.finish(first.id))
    let second = try #require(end.replacementRun)
    #expect(!end.shouldPublishStopped && second.id != first.id)
    #expect(runs.finish(first.id) == nil, "a run ends once")
    #expect(runs.requestStart(inputStartToken: token) == .alreadyRunning)
    #expect(runs.listeningRunID() == nil, "the second run must be enabled too")
    #expect(runs.activate(second.id, enable: { true }))
    #expect(runs.listeningRunID() == second.id)
    #expect(runs.finish(second.id) == .init(shouldPublishStopped: true, replacementRun: nil))
}

@Test("A stop takes back a start that waits, and ends a run that has no thread yet")
func stopBeforeTheThread() throws {
    let runs = Runs(), token = try inputStartToken()
    let first = try runs.begin(token)
    runs.stop()
    #expect(runs.requestStart(inputStartToken: token) == .deferredUntilStopCompletes)
    runs.stop()
    #expect(runs.finish(first.id)?.replacementRun == nil)

    let second = try runs.begin(token)
    #expect(runs.isWanted(second.id))
    runs.stop()
    #expect(!runs.isWanted(second.id))
    #expect(runs.requestStart(inputStartToken: token) == .deferredUntilStopCompletes)
    let third = try #require(runs.finish(second.id)?.replacementRun)
    #expect(runs.isWanted(third.id))
}

/// Often, one reason for a stop follows right after another, for example when the Mac is locked. The thread of the run
/// can end between the two.
@Test("Each stop turns off the event tap of the run, until its thread has closed the tap")
func stopsOneAfterTheOther() throws {
    let runs = Runs(), token = try inputStartToken()
    let first = try runs.begin(token), tap = try runs.installTap(of: first)
    #expect(runs.stop() == [tap])
    #expect(runs.stop() == [tap])
    runs.removeTap(of: first.id)
    #expect(runs.stop().isEmpty)

    #expect(runs.finish(first.id) != nil)
    let second = try runs.begin(token), secondTap = try runs.installTap(of: second)
    runs.removeTap(of: first.id)
    #expect(runs.stop() == [secondTap])
}

@Test("The thread of a run waits with the end of its event tap until a stop has turned it off")
func tapInUse() throws {
    let runs = Runs(), run = try runs.begin(try inputStartToken())
    _ = try runs.installTap(of: run)
    let stopUsesTheTap = PausePoint(), isRemoved = Locked(false)
    let stop = onAnotherThread {
        var wasRemoved = false
        _ = runs.requestStop { _ in
            stopUsesTheTap.stop()
            wasRemoved = isRemoved.value
        }
        return wasRemoved
    }
    #expect(stopUsesTheTap.waitUntilReached())
    let end = onAnotherThread {
        runs.removeTap(of: run.id)
        isRemoved.value = true
    }
    // Without the wait, the end would come now.
    Thread.sleep(forTimeInterval: 0.05)
    stopUsesTheTap.resume()
    #expect(try stop.first() == false)
    #expect(end.waitForCount(1))
}

@Test("A run whose tap macOS does not run does not listen")
func runWithoutItsTap() throws {
    let runs = Runs(), token = try inputStartToken()
    let run = try runs.begin(token)
    #expect(!runs.activate(run.id, enable: { false }))
    #expect(runs.listeningRunID() == nil)
    #expect(runs.claimFailure(for: run.id), "this can be told as a failure")
}

@Test("Only the current run can fail, and only once")
func failureOfARun() throws {
    let runs = Runs(), token = try inputStartToken()
    let run = try runs.begin(token)
    #expect(runs.activate(run.id, enable: { true }))
    #expect(!runs.claimFailure(for: run.id + 1))
    #expect(runs.listeningRunID() == run.id)
    #expect(runs.claimFailure(for: run.id))
    #expect(runs.listeningRunID() == nil)
    #expect(!runs.claimFailure(for: run.id))
}
