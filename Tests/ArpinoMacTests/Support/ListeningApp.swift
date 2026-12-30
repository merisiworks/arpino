import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// Arpino's listener with everything that stops it and starts it again, connected as in `AppDelegate`. The parts are
/// the app's own. The person, macOS and the time belong to the test.
///
/// After each step of the test, everything that it caused has happened, and the menu shows it. After a step on the
/// `stage` itself, call `settle()`.
@MainActor
final class ListeningApp {
    let stage: RuntimeStage
    private let session = FakeLoginSession()
    private var listener: MacActivationTap!
    private var loginSession: MacRuntimeLifecycleSafetyMonitor!
    private var controller: ListeningController!
    private var pauseKeys: PauseKeys!
    private var menuUser: MenuUser!

    private var displays = DisplaySnapshot.oneDisplay
    private let runs = Locked<[MacActivationTapRunCoordinator.ReservedRun]>([])
    private var lastServedRun: UInt64 = 0
    /// False while macOS hands out keyboard taps that never get a key.
    var macOSRunsListeners = true

    /// What must happen on the main queue, and how many statuses were on their way there before it.
    private let mainQueue = Locked<[(statusesBefore: Int, work: @MainActor @Sendable () -> Void)]>([])
    private var statusesSeen = 0
    /// While this is true, whatever must happen on the main queue waits.
    var mainQueueWaits = false { didSet { settle() } }
    private var plans: [(due: TimeInterval, work: @MainActor () -> Void)] = []
    /// macOS has no such key, so it gets no hot key from these tests. The listener takes it all the same.
    private let pauseChord = KeyChord(physicalKey: "NotAKey", modifiers: [.control, .option, .command])

    init(hasPermission: Bool = true, kernel: (SafetyKernel) -> any SafetyKernelControlling = { $0 }) {
        stage = RuntimeStage(kernel: kernel)
        let runtime = stage.runtime
        let permission = stage.hasPermission
        let listener = MacActivationTap(
            runtime: runtime, hasPermission: { permission.value }, threadStandIn: { [runs] in runs.append($0) },
            statusHandler: { _ in })
        self.listener = listener
        loginSession = session.monitor(
            of: runtime, stopInput: { listener.stop() },
            sessionIsBack: { [weak self] in self?.onMainQueue { $0.environmentChanged() } })
        loginSession.start()
        let after = { @MainActor [unowned self] (delay: TimeInterval, work: @escaping @MainActor () -> Void) in
            plans.append((now + delay, work))
        }
        controller = ListeningController(
            runtime: runtime, listener: listener, loginSession: loginSession,
            environment: { [unowned self] in
                looksForReturn += 1
                return environment
            }, after: after, now: { [unowned self] in now })
        pauseKeys = PauseKeys(
            isDown: { _ in false }, after: after,
            onMainThread: { [weak self] work in self?.onMainQueue { _ in work() } },
            now: { [unowned self] in now }, stop: { runtime.setPaused(true) },
            // What follows from it comes afterwards, as in the app. Another press on the main queue is a part of that.
            action: { [unowned self] hasStopped in
                pauseKeyActions += 1
                controller.pauseKeysPressed(hasStopped: hasStopped)
            })
        pauseKeys.install(pauseChord)
        menuUser = MenuUser { [unowned self] in perform($0) }
        if !hasPermission {
            permission.value = false
            runtime.replaceEnvironment(environment)
        }
        settle()
    }

    isolated deinit { loginSession.stop() }

    private var environment: RuntimeEnvironment {
        stage.environment.with(\.displaySnapshot, displays).with(\.capability.hasPermission, stage.hasPermission.value)
    }

    // MARK: What the person sees

    var state: ListeningState { controller.state }
    /// The first lines of the menu.
    var words: MenuStatus { MenuStatus(.example(state)) }
    /// How often the listener has begun.
    var starts: Int { runs.value.count }
    /// How often Arpino has read the displays and the settings for a return.
    private(set) var looksForReturn = 0
    /// How often the Pause keys have paused or resumed.
    private(set) var pauseKeyActions = 0

    // MARK: What the person does

    /// Chooses from the menu what it showed last. While the main queue waits, that can be out of date.
    func choose(_ title: String) throws { try menuUser.choose(title, in: menuUser.menus.statusMenu) }

    /// While the listener runs, it takes these keys, and everything stops at once. Otherwise they are a hot key.
    func pressPauseKeys() {
        if listener.listeningRunID != nil {
            #expect(pauseKeys.take(pauseChord))
        } else {
            let time = now
            onMainQueue { $0.pauseKeys.hotKeyPressed(at: time) }
        }
        settle()
    }

    func perform(_ command: AppMenus.Command) {
        switch command {
        case .pause: controller.pause()
        case .resume: controller.resume()
        default: Issue.record("\(command) is neither Pause nor Resume")
        }
        settle()
    }

    /// The person holds an item in Free Mode.
    func beginDrag() {
        stage.openFreeMode()
        stage.press("Space")
        #expect(stage.pointer.heldButtons == [.primary])
    }

    /// Turns the switch for Arpino in System Settings. The permission center reports it on a thread of its own.
    func setPermission(_ isOn: Bool) {
        stage.hasPermission.value = isOn
        stage.kernel.permissionDidRefresh()
        if !isOn {
            stage.runtime.handleSafetyFailure(.permissionLost)
            listener.stop()
        }
        onMainQueue { $0.environmentChanged(asksForRelease: false) }
        settle()
    }

    /// macOS does not always say that something has changed.
    func connect(_ displays: DisplaySnapshot, isReported: Bool = true) {
        self.displays = displays
        if isReported { environmentChanged() }
        settle()
    }

    func quit() {
        stage.runtime.prepareForTermination { _ in }
        loginSession.stop()
        listener.stop()
        settle()
    }

    // MARK: What macOS does

    func begin(_ interruption: FakeLoginSession.Interruption) {
        session.begin(interruption)
        settle()
    }

    func end(_ interruption: FakeLoginSession.Interruption) {
        session.end(interruption)
        settle()
    }

    /// Switches the keyboard tap off. The thread of the listener hears of it.
    func switchTapOff() throws {
        guard let listener, let run = listener.listeningRunID else { return }
        _ = try onAnotherThread {
            listener.router(forRun: run).route(type: .tapDisabledByTimeout, event: .key(0)) == nil
        }.first()
        settle()
    }

    /// The main thread hangs for more than a second. That does not matter unless a mode is open.
    func stall() {
        if stage.phase == .ready { stage.openGrid() }
        stage.mainThreadHangs.value = true
        advance(to: now + 1.2)
        stage.mainThreadHangs.value = false
        settle()
    }

    /// From now on, macOS refuses to let go of a button. Counts how often Arpino asks for that.
    @discardableResult
    func refuseReleases() -> Locked<Int> {
        let tries = Locked(0)
        stage.pointer.decide {
            guard $0.primitive.isRelease else { return .arrives }
            tries.increment()
            return .isRefused
        }
        return tries
    }

    /// The next try to let go of the button works, and it comes now.
    func confirmReleases() {
        stage.pointer.decide { _ in .arrives }
        stage.kernel.permissionDidRefresh()
        settle()
    }

    // MARK: Time

    private var now: TimeInterval { TimeInterval(stage.clock.value) / 1_000_000_000 }

    /// Lets time pass. What was planned for a moment on the way happens then.
    func pass(_ seconds: TimeInterval) {
        let end = now + seconds
        while let next = plans.indices.min(by: { plans[$0].due < plans[$1].due }), plans[next].due <= end {
            let plan = plans.remove(at: next)
            advance(to: plan.due)
            plan.work()
            settle()
        }
        advance(to: end)
    }

    private func advance(to moment: TimeInterval) {
        stage.advance(by: .seconds(max(0, moment - now)))
        settle()
    }

    // MARK: The main queue

    private nonisolated func onMainQueue(_ work: @escaping @MainActor @Sendable (ListeningApp) -> Void) {
        mainQueue.append((stage.statuses.count, { [weak self] in
            if let self { work(self) }
        }))
    }

    private func environmentChanged(asksForRelease: Bool = true) {
        stage.runtime.replaceEnvironment(environment, asksForRelease: asksForRelease)
        controller.lookAgain()
    }

    func settle() {
        guard !mainQueueWaits else { return }
        repeat {
            stage.settle()
            serveListener()
        } while doNextWork()
        menuUser.menus.show(.example(state))
    }

    private func doNextWork() -> Bool {
        let seen = statusesSeen
        let next = mainQueue.update { waiting in
            waiting.first.map { $0.statusesBefore <= seen } == true ? waiting.removeFirst() : nil
        }
        if let next {
            next.work()
        } else if statusesSeen < stage.statuses.count {
            statusesSeen += 1
            controller.lookAgain()
        } else {
            return false
        }
        return true
    }

    /// macOS runs a listener that has just begun, or refuses to. The thread of one that has stopped or failed ends.
    private func serveListener() {
        guard let run = runs.value.last else { return }
        if run.id != lastServedRun {
            lastServedRun = run.id
            let answer = MacEventTapNativeState(portValid: true, sourceAttached: true, tapEnabled: macOSRunsListeners)
            _ = listener.activate(run, enable: {}, nativeState: { answer })
        }
        if listener.listeningRunID != run.id { _ = listener.runs.finish(run.id) }
    }
}
