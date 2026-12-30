import ArpinoCore
import Foundation

/// Stops and starts the keyboard listener, and starts it again by itself as soon as it can.
///
/// Only a Pause always needs the person. After a fault that comes again and again, Arpino waits for a Resume, or until
/// something else changes more than a minute later, such as a display. All other stops end by themselves: sleep, a
/// lock, a change of user, a fault of the keyboard tap, a stall of the main thread, a missing permission, a missing
/// display, and a button whose release macOS confirms late.
///
/// Whatever can end a stop calls `lookAgain()`. That only looks at how things stand now, so it does not matter which
/// event came, in which order, or how often. A display can be back without any event, so Arpino looks for one itself.
@MainActor
public final class ListeningController {
    private let runtime: AppRuntime
    private let listener: MacActivationTap
    private let loginSession: MacRuntimeLifecycleSafetyMonitor
    private let environment: () -> RuntimeEnvironment
    private let after: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void
    private let now: () -> TimeInterval

    private var isPausedByPerson = false
    private var hasGivenUp = false
    /// When Arpino came back after a fault.
    private var returnsFromFaults: [TimeInterval] = []
    /// How often Arpino has looked for a display since the last one went away.
    private var looksForDisplay = 0
    /// Grows with each look and each command. A return that was planned before is then out of date.
    private var round = 0

    /// - Parameters:
    ///   - environment: Makes the environment for a return.
    ///   - after: Runs a closure some seconds later.
    public init(
        runtime: AppRuntime, listener: MacActivationTap, loginSession: MacRuntimeLifecycleSafetyMonitor,
        environment: @escaping () -> RuntimeEnvironment,
        after: @escaping @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Void,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.runtime = runtime
        self.listener = listener
        self.loginSession = loginSession
        self.environment = environment
        self.after = after
        self.now = now
    }

    public var state: ListeningState {
        ListeningState(runtime.condition, tapRuns: listener.listeningRunID != nil, isPausedByPerson: isPausedByPerson,
                       hasGivenUp: hasGivenUp)
    }

    // MARK: Commands of the person

    /// Lets go of every button and key, closes what is open, and keeps Arpino stopped until Resume. If macOS has not
    /// confirmed the release of a button, each Pause asks for it again.
    public func pause() { pause(stopsRuntime: true) }

    private func pause(stopsRuntime: Bool) {
        guard state.pauseItem != .unavailable else { return }
        // This comes first, because everything that starts the listener looks at it.
        isPausedByPerson = true
        round += 1
        if stopsRuntime { runtime.setPaused(true) }
        listener.stop()
    }

    /// The Pause keys do what the Pause item of the menu offers.
    ///
    /// - Parameter hasStopped: The listener took the keys, and they have stopped the runtime on its thread. So they
    ///   mean a Pause, whatever has happened since then.
    public func pauseKeysPressed(hasStopped: Bool) {
        if hasStopped {
            // A second stop would only ask for the release of a button once more than planned. But something can have
            // started the runtime again.
            pause(stopsRuntime: state.runtimeIsRunning)
        } else {
            switch state.pauseItem {
            case .pause, .releaseAndPause: pause()
            case .resume: resume()
            case .unavailable: break
            }
        }
    }

    /// Does nothing if the menu offers no Resume any more, for example because Arpino has come back by itself.
    public func resume() {
        guard state.pauseItem == .resume else { return }
        isPausedByPerson = false
        returnsFromFaults = []
        round += 1
        recover(byPerson: true)
    }

    // MARK: Starting by itself

    /// Starts the listener if Arpino is ready. After a stop that has ended, Arpino gets ready first.
    public func lookAgain() {
        round += 1
        hasGivenUp = false
        guard !isPausedByPerson else { return }
        let condition = runtime.condition
        if condition.missing != .noDisplay { looksForDisplay = 0 }
        switch condition.phase {
        case .ready:
            if listener.listeningRunID == nil { loginSession.performIfSessionSafe { listener.start() } }
        case .paused, .unavailable:
            // During the release warning the listener goes on: the opening keys ask for the release again.
            if condition.status == .unavailable(.pointerReleaseUnconfirmed) { return }
            listener.stop()
            guard !state.needsResume else { return }
            switch condition.missing {
            // Also if a button may still be down. As soon as there is a display, Arpino asks for its release again.
            case .noDisplay: planLookForDisplay()
            case nil where !condition.releaseIsUnconfirmed:
                planReturn(fromFault: condition.status == .unavailable(.tapFailure)
                    || condition.status == .unavailable(.runtimeHeartbeatStalled))
            default: break
            }
        case .stopped, .modeOpen, .quitting: break
        }
    }

    /// Several events can come together, for example when a display is back. The return waits for the last one.
    ///
    /// A fault is a tap that macOS has turned off, or a stall of the main thread. After it, the return waits longer
    /// each time. With a fourth fault in a minute, something is wrong, and Arpino stops trying.
    private func planReturn(fromFault: Bool) {
        var delay = 0.5
        if fromFault {
            returnsFromFaults.removeAll { now() - $0 >= 60 }
            hasGivenUp = returnsFromFaults.count >= 3
            if hasGivenUp { return }
            delay *= pow(4, Double(returnsFromFaults.count))
        }
        plan(after: delay) { controller in
            if controller.recover(byPerson: false), fromFault { controller.returnsFromFaults.append(controller.now()) }
        }
    }

    /// After a wake, one of two displays can need a moment longer than the other, and macOS does not always report when
    /// it is there. Until then their lists do not agree, and Arpino has no display at all. So it looks again after half
    /// a second, after one more second, and from then on every two seconds.
    private func planLookForDisplay() {
        plan(after: min(2, 0.5 * pow(2, Double(looksForDisplay)))) { controller in
            controller.looksForDisplay += 1
            controller.recover(byPerson: false)
        }
    }

    /// Runs `work` later, unless something else happens before.
    private func plan(after delay: TimeInterval, _ work: @escaping @MainActor (ListeningController) -> Void) {
        after(delay) { [weak self, round] in
            if let self, round == self.round { work(self) }
        }
    }

    /// Makes the runtime ready. The status that follows starts the listener. False if Arpino is not back.
    @discardableResult
    private func recover(byPerson: Bool) -> Bool {
        // If the login session is not usable, its return comes back here.
        guard loginSession.recover(byPerson: byPerson, {
            listener.stop()
            let token = runtime.issueExplicitRecoveryToken()
            guard runtime.replaceEnvironment(environment(), explicitRecoveryToken: token) else { return }
            runtime.setPaused(false)
        }) else { return false }
        if runtime.condition.phase == .ready { return true }
        // The last event of the pointer is still on its way, and nothing reports its end.
        lookAgain()
        return false
    }
}
