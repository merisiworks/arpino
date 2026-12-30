import CoreFoundation
import CoreGraphics
import Foundation
import ArpinoCore

/// What the listener says about itself. The runtime says why it failed.
public enum MacActivationTapStatus: Equatable, Sendable {
    case starting
    case started
    case stopped
}

/// The keyboard listener: an event tap that gets every key, click and scroll before the app in front does.
/// `MacActivationTapEventRouter` decides which events Arpino takes.
///
/// Each start makes a run, with a thread of its own. The thread ends some time after the stop.
/// `MacActivationTapRunCoordinator` keeps the runs apart, so that there are never two event taps.
public final class MacActivationTap: @unchecked Sendable {
    typealias Run = MacActivationTapRunCoordinator.ReservedRun

    private let runtime: AppRuntime
    private let hasPermission: @Sendable () -> Bool
    private let pageMotion: PageMotion
    private let takesForPause: @Sendable (KeyChord) -> Bool
    let runs = MacActivationTapRunCoordinator()
    /// A test gets each run here, in place of its thread. Nil in the app.
    private let threadStandIn: (@Sendable (Run) -> Void)?
    private let statusHandler: @Sendable (MacActivationTapStatus) -> Void

    public convenience init(
        runtime: AppRuntime,
        hasPermission: @escaping @Sendable () -> Bool,
        pageMotion: PageMotion,
        takesForPause: @escaping @Sendable (KeyChord) -> Bool,
        statusHandler: @escaping @Sendable (MacActivationTapStatus) -> Void
    ) {
        self.init(runtime: runtime, hasPermission: hasPermission, pageMotion: pageMotion,
                  takesForPause: takesForPause, threadStandIn: nil, statusHandler: statusHandler)
    }

    init(
        runtime: AppRuntime,
        hasPermission: @escaping @Sendable () -> Bool,
        pageMotion: PageMotion = PageMotion(),
        takesForPause: @escaping @Sendable (KeyChord) -> Bool = { _ in false },
        threadStandIn: (@Sendable (Run) -> Void)?,
        statusHandler: @escaping @Sendable (MacActivationTapStatus) -> Void
    ) {
        self.runtime = runtime
        self.hasPermission = hasPermission
        self.pageMotion = pageMotion
        self.takesForPause = takesForPause
        self.threadStandIn = threadStandIn
        self.statusHandler = statusHandler
    }

    // MARK: Start and stop

    /// True if a run has begun, or begins as soon as the last one has ended. Whether macOS runs it shows later, in
    /// `listeningRunID`.
    @discardableResult
    public func start() -> Bool {
        guard let token = runtime.issueInputStartToken() else { return false }
        guard hasPermission() else {
            runtime.inputStreamDisconnected(failure: .permissionLost)
            return false
        }
        switch runs.requestStart(inputStartToken: token) {
        case .begin(let run):
            return begin(run)
        case .deferredUntilStopCompletes:
            guard runtime.permitsInputStart(token) else {
                runs.cancelDeferredRestart(inputStartToken: token)
                return false
            }
            return true
        case .alreadyRunning:
            return false
        }
    }

    /// Gives a run its thread, unless Arpino has stopped since the start. Then a newer start can wait for the end of
    /// this run already.
    @discardableResult
    func begin(_ run: Run) -> Bool {
        guard runtime.permitsInputStart(run.inputStartToken), runs.isWanted(run.id) else {
            finish(run.id)
            return false
        }
        statusHandler(.starting)
        if let threadStandIn {
            threadStandIn(run)
        } else {
            let thread = Thread { [weak self] in self?.runThread(of: run) }
            thread.name = "Arpino keyboard listener"
            // Every key of every app waits for this thread, also while the Mac is busy.
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        return true
    }

    /// A run has ended, or could not begin. A start that waited for that gets its own run now.
    private func finish(_ runID: UInt64) {
        guard let end = runs.finish(runID) else { return }
        if let next = end.replacementRun {
            begin(next)
        } else if end.shouldPublishStopped {
            statusHandler(.stopped)
        }
    }

    /// Stops listening. The kernel lets go of everything, and Arpino becomes unavailable unless it is paused.
    public func stop() {
        // From here until the next run nobody sees whether a page scrolls.
        pageMotion.noteMove()
        let runLoop = runs.requestStop { CGEvent.tapEnable(tap: $0, enable: false) }
        runtime.inputStreamDisconnected()
        if let runLoop { CFRunLoopStop(runLoop) }
    }

    /// The run that listens: macOS runs its event tap, and it has not begun to stop or failed. Nil when nothing
    /// listens. The saved choice of Pointer Actions may come back only for such a run, not after a mere `start()`.
    public var listeningRunID: UInt64? { runs.listeningRunID() }

    // MARK: The thread of a run

    private func runThread(of run: Run) {
        autoreleasepool {
            let router = Unmanaged.passRetained(router(forRun: run.id))
            defer { router.release() }
            listen(run, router: router.toOpaque())
            finish(run.id)
        }
    }

    /// Listens until the run is stopped or fails. Returns at once if macOS or the runtime refuses.
    private func listen(_ run: Run, router: UnsafeMutableRawPointer) {
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: MacActivationTapEventRouter.eventMask,
            callback: arpinoActivationTapCallback, userInfo: router
        ) else {
            fail(.tapFailure, runID: run.id)
            return
        }
        // The port and its source hold each other. Without this, macOS would keep every tap until Arpino quits.
        defer {
            runs.removeTap(of: run.id)
            CFMachPortInvalidate(tap)
        }
        guard let runLoop = CFRunLoopGetCurrent(),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            fail(.tapFailure, runID: run.id)
            return
        }
        // A lost permission also stops the listener from outside, as soon as the permission center sees it. This timer
        // is the listener's own look.
        let permissionTimer = MacActivationTapCapabilityTimer(runLoop: runLoop, pace: .shared) { [weak self] in
            self?.checkPermission(runID: run.id)
        }
        guard runs.install(tap: tap, runLoop: runLoop, for: run.id) else {
            CGEvent.tapEnable(tap: tap, enable: false)
            return
        }
        CFRunLoopAddSource(runLoop, source, .commonModes)
        permissionTimer.install()
        if activate(run, enable: { CGEvent.tapEnable(tap: tap, enable: true) },
                    nativeState: { .live(tap: tap, source: source, runLoop: runLoop) }) {
            CFRunLoopRun()
        }
        CGEvent.tapEnable(tap: tap, enable: false)
        permissionTimer.remove()
        CFRunLoopRemoveSource(runLoop, source, .commonModes)
    }

    /// Enables the event tap if the runtime still permits it, and asks macOS whether it runs. If macOS does not run it,
    /// that is a fault, as if macOS had switched it off. True if the run listens now.
    func activate(_ run: Run, enable: () -> Void, nativeState: () -> MacEventTapNativeState) -> Bool {
        var wasEnabled = false
        let listens = runs.activate(run.id) {
            wasEnabled = runtime.performIfInputStartPermitted(run.inputStartToken, enable)
            return wasEnabled && nativeState().isListening
        }
        if listens {
            statusHandler(.started)
        } else if wasEnabled {
            fail(.tapFailure, runID: run.id)
        }
        return listens
    }

    /// What gets the events of a run.
    func router(forRun runID: UInt64) -> MacActivationTapEventRouter {
        MacActivationTapEventRouter(
            runtime: runtime, pageMotion: pageMotion, takesForPause: takesForPause,
            reportTapFailure: { [weak self] in self?.fail(.tapFailure, runID: runID) })
    }

    func checkPermission(runID: UInt64) {
        guard !hasPermission() else { return }
        fail(.permissionLost, runID: runID)
        CFRunLoopStop(CFRunLoopGetCurrent())
    }

    /// Reports a failure once, and only if the run has not begun to stop.
    private func fail(_ failure: RuntimeSafetyFailure, runID: UInt64) {
        // From here until the next run nobody sees whether a page scrolls.
        pageMotion.noteMove()
        guard runs.claimFailure(for: runID) else { return }
        runtime.inputStreamDisconnected(failure: failure)
    }
}

/// macOS calls this for each event, on the thread of the run.
private func arpinoActivationTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let router = Unmanaged<MacActivationTapEventRouter>.fromOpaque(userInfo).takeUnretainedValue()
    return router.route(type: type, event: event).map { Unmanaged.passUnretained($0) }
}
