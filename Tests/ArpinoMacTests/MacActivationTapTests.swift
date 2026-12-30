import Carbon.HIToolbox
import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// How the listener starts, stops and fails. Each start makes a new run, with its own thread and its own event tap. Here
// a run has neither: the test says what macOS does with it.

private final class TestedListener: @unchecked Sendable {
    let kernel = CountingKernel()
    let pageMotion = PageMotion()
    let tap: MacActivationTap
    /// The runs that got as far as their thread.
    let started = Locked<[MacActivationTapRunCoordinator.ReservedRun]>([])
    /// What the listener says about itself.
    let tapStatuses = Locked<[MacActivationTapStatus]>([])
    let permissionIsGiven = Locked(true)
    /// Runs in the middle of a start, while it reads the permission.
    let duringStart = Hook()
    private let ready: ReadyRuntime

    var runtime: AppRuntime { ready.runtime }
    var status: RuntimeStatus? { ready.statuses.value.last }
    func resume() { ready.resume() }

    init() {
        ready = ReadyRuntime(kernel: kernel)
        tap = MacActivationTap(
            runtime: ready.runtime,
            hasPermission: { [permissionIsGiven, duringStart] in
                duringStart.pass()
                let isGiven = permissionIsGiven.value
                return isGiven
            },
            pageMotion: pageMotion,
            takesForPause: { $0.physicalKey == "P" },
            threadStandIn: { [started] run in started.append(run) },
            statusHandler: { [tapStatuses] in tapStatuses.append($0) })
    }

    /// The thread of the last start enables its event tap. `state` is what macOS makes of it. True if the run listens
    /// now.
    func enable(_ state: MacEventTapNativeState = .listening, enables: Locked<Int> = Locked(0)) throws -> Bool {
        tap.activate(try #require(started.value.last), enable: { enables.increment() }, nativeState: { state })
    }

    /// Starts a run that macOS then runs.
    func listen() throws -> UInt64 {
        #expect(tap.start())
        #expect(try enable())
        return try #require(tap.listeningRunID)
    }
}

private extension MacEventTapNativeState {
    static let listening = Self(portValid: true, sourceAttached: true, tapEnabled: true)
}

@Test("The listener starts only while Arpino is ready and has its permission", arguments: [false, true], [false, true])
func listenerStart(isReady: Bool, permissionIsGiven: Bool) {
    let listener = TestedListener()
    if !isReady { #expect(listener.runtime.handleSafetyFailure(.systemSessionUnavailable)) }
    listener.permissionIsGiven.value = permissionIsGiven
    let starts = isReady && permissionIsGiven
    #expect(listener.tap.start() == starts)
    #expect(listener.started.value.count == (starts ? 1 : 0))
    #expect(!listener.tap.start(), "one run at a time")
    #expect(listener.started.value.count == (starts ? 1 : 0))
    // The first reason why Arpino is not ready stays.
    #expect(listener.status == (!isReady ? .unavailable(.systemSessionUnavailable)
        : permissionIsGiven ? .ready : .unavailable(.permissionLost)))
    #expect(listener.tapStatuses.value == (starts ? [.starting] : []))
}

@Test("A stop in the middle of a start wins, also when that start waits for the end of an earlier run",
      arguments: [false, true])
func stopDuringAStart(anEarlierRunEnds: Bool) {
    let listener = TestedListener()
    if anEarlierRunEnds {
        #expect(listener.tap.start())
        listener.tap.stop()
        listener.resume()
        #expect(listener.status == .ready)
    }
    let earlier = listener.started.value
    listener.duringStart.once { [unowned listener] in
        _ = listener.runtime.handleSafetyFailure(.systemSessionUnavailable)
        listener.tap.stop()
    }
    #expect(!listener.tap.start())
    #expect(listener.duringStart.runs == 1 && listener.started.value == earlier)
    #expect(listener.status == .unavailable(.systemSessionUnavailable))
    if let run = earlier.first {
        #expect(listener.tap.runs.finish(run.id) == .init(shouldPublishStopped: true, replacementRun: nil))
    }
    listener.resume()
    #expect(listener.tap.start(), "There is room for the next run")
}

/// The thread of the first run makes room for the second one. Before it begins that, Arpino stops and starts once more.
@Test("If a run is out of date before it begins, the newer start that waits behind it begins in its place")
func startBehindAnOldRun() throws {
    let listener = TestedListener()
    #expect(listener.tap.start())
    func startAgain() {
        listener.tap.stop()
        listener.resume()
        #expect(listener.tap.start())
    }
    startAgain()
    let first = try #require(listener.started.value.last)
    let second = try #require(listener.tap.runs.finish(first.id)?.replacementRun)
    startAgain()
    #expect(!listener.tap.begin(second))
    #expect(listener.started.value.count == 2 && listener.started.value.last != second)
    #expect(try listener.enable())
    #expect(listener.tap.listeningRunID == listener.started.value.last?.id)
}

/// The stop comes from another thread, and the runtime hears of it a moment later.
@Test("If a stop comes at the very moment in which a run begins, the run gets no thread")
func stopRightBeforeARun() throws {
    let listener = TestedListener()
    #expect(listener.tap.start())
    listener.tap.stop()
    listener.resume()
    #expect(listener.tap.start())
    let first = try #require(listener.started.value.last)
    let second = try #require(listener.tap.runs.finish(first.id)?.replacementRun)
    let runLoop = listener.tap.runs.requestStop { _ in }
    #expect(runLoop == nil && listener.runtime.permitsInputStart(second.inputStartToken))
    #expect(!listener.tap.begin(second))
    #expect(listener.started.value == [first] && listener.tapStatuses.value == [.starting, .stopped])
}

@Test("A stop always tells the kernel, and Arpino becomes unavailable unless it is paused or has another reason")
func listenerStop() throws {
    let listener = TestedListener()
    let page = listener.pageMotion.revision
    listener.tap.stop()
    #expect(listener.kernel.disconnects.value == 1)
    #expect(listener.status == .unavailable(.tapFailure))
    #expect(!listener.pageMotion.isUnchanged(since: page), "nobody sees whether the page moves")

    listener.resume()
    listener.runtime.setPaused(true)
    listener.tap.stop()
    #expect(listener.kernel.disconnects.value == 2 && listener.status == .paused)
    // The pause is over, so the next stop counts again.
    listener.runtime.setPaused(false)
    listener.tap.stop()
    #expect(listener.kernel.disconnects.value == 3 && listener.status == .unavailable(.tapFailure))

    listener.resume()
    #expect(listener.runtime.handleSafetyFailure(.systemSessionUnavailable))
    listener.tap.stop()
    #expect(listener.kernel.disconnects.value == 4)
    #expect(listener.status == .unavailable(.systemSessionUnavailable))
}

@Test("A run listens from the moment macOS runs its tap until the stop begins")
func listeningRun() throws {
    let listener = TestedListener()
    #expect(listener.tap.listeningRunID == nil)
    #expect(listener.tap.start())
    #expect(listener.tap.listeningRunID == nil, "macOS does not run it yet")
    #expect(try listener.enable())
    #expect(listener.tap.listeningRunID == listener.started.value.last?.id)
    #expect(listener.tapStatuses.value == [.starting, .started])
    listener.tap.stop()
    #expect(listener.tap.listeningRunID == nil, "its thread may still be running")
}

@Test("If macOS does not run a tap after all, Arpino says so, and the next run can listen",
      arguments: [MacEventTapNativeState(portValid: false, sourceAttached: true, tapEnabled: true),
                  .init(portValid: true, sourceAttached: false, tapEnabled: true),
                  .init(portValid: true, sourceAttached: true, tapEnabled: false),
                  .init(portValid: false, sourceAttached: false, tapEnabled: false)])
func tapThatDoesNotRun(state: MacEventTapNativeState) throws {
    let listener = TestedListener()
    let page = listener.pageMotion.revision
    #expect(listener.tap.start())
    let enables = Locked(0)
    #expect(try !listener.enable(state, enables: enables))
    #expect(enables.value == 1)
    #expect(listener.tap.listeningRunID == nil && listener.tapStatuses.value == [.starting])
    #expect(listener.kernel.disconnects.value == 1)
    #expect(listener.status == .unavailable(.tapFailure))
    #expect(!listener.pageMotion.isUnchanged(since: page))
    // The failure was told already, so the end of the run is not told as a stop.
    let failed = try #require(listener.started.value.last)
    #expect(listener.tap.runs.finish(failed.id) == .init(shouldPublishStopped: false, replacementRun: nil))

    listener.resume()
    let next = try listener.listen()
    #expect(next == listener.started.value.last?.id && next != failed.id)
    #expect(listener.tapStatuses.value == [.starting, .starting, .started])
}

@Test("When macOS switches the tap of a run off, that is one fault, however often macOS says so")
func tapIsSwitchedOff() throws {
    let listener = TestedListener()
    let run = try listener.listen()
    let page = listener.pageMotion.revision
    let event = CGEvent.key(kVK_ANSI_A)
    for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
        #expect(listener.tap.router(forRun: run).route(type: type, event: event) === event)
        #expect(listener.kernel.disconnects.value == 1)
    }
    #expect(listener.tap.listeningRunID == nil && listener.status == .unavailable(.tapFailure))
    #expect(!listener.pageMotion.isUnchanged(since: page))
}

@Test("Each run takes the shortcut for Pause")
func pauseShortcutOfARun() throws {
    let listener = TestedListener()
    let router = listener.tap.router(forRun: try listener.listen())
    #expect(router.route(type: .keyDown, event: .key(kVK_ANSI_P)) == nil)
    let other = CGEvent.key(kVK_ANSI_A)
    #expect(router.route(type: .keyDown, event: other) === other)
}

@Test("A permission that is lost while the listener runs ends the run, and Arpino says so")
func permissionIsLost() throws {
    let listener = TestedListener()
    let run = try listener.listen()
    listener.tap.checkPermission(runID: run)
    #expect(listener.tap.listeningRunID == run && listener.status == .ready)
    listener.permissionIsGiven.value = false
    listener.tap.checkPermission(runID: run)
    #expect(listener.tap.listeningRunID == nil)
    #expect(listener.status == .unavailable(.permissionLost))
    #expect(listener.kernel.disconnects.value == 1)
}

@Test("A run that the runtime refuses at the last moment enables nothing")
func runThatTheRuntimeRefuses() throws {
    let listener = TestedListener()
    #expect(listener.tap.start())
    #expect(listener.runtime.handleSafetyFailure(.systemSessionUnavailable))
    let run = try #require(listener.started.value.last)
    #expect(!listener.tap.activate(run, enable: { Issue.record("enabled") }, nativeState: {
        Issue.record("asked macOS")
        return .listening
    }))
    #expect(listener.tap.listeningRunID == nil && listener.tapStatuses.value == [.starting])
    #expect(listener.kernel.disconnects.value == 0)
}
