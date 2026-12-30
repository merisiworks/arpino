import Testing
@testable import ArpinoCore

/// While a mode is open, its keys go to Arpino. If the main thread of the app hangs then, no key could close the mode.
/// So the app reports to the kernel all the time. After a second without a report, the watchdog closes the mode from
/// its own thread, and nothing opens again before the app has made itself ready again.
@Suite("When the app hangs")
struct HeartbeatTests {
    // MARK: The limit

    @Test("A mode closes after a second of silence, and not earlier")
    func silence() throws {
        let stage = KernelStage(), kernel = stage.kernel
        try kernel.open(.grid)
        stage.letPass(almostTooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .healthy && kernel.hasOpenMode())
        stage.letPass(.nanoseconds(1))
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .tripped && !kernel.hasOpenMode())
    }

    @Test("Each report of the app gives the mode another second")
    func reports() throws {
        let stage = KernelStage(), kernel = stage.kernel
        try kernel.open(.grid)
        for _ in 1...3 {
            stage.letPass(almostTooLong)
            #expect(kernel.renewRuntimeHeartbeat())
        }
        stage.letPass(almostTooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .healthy)
        stage.letPass(.nanoseconds(1))
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .tripped)
    }

    /// Other threads could still do all of this while the main thread hangs.
    @Test("Only a report counts, not a key, a move, a scroll or a drag", arguments: Activity.allCases)
    private func activity(_ activity: Activity) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        stage.letPass(.milliseconds(200))
        try activity.happen(in: session)
        stage.letPass(almostTooLong - .milliseconds(200))
        #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .healthy)
        stage.letPass(.nanoseconds(1))
        #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .tripped)
    }

    /// When the Mac wakes up, all of these can be the first.
    @Test("Whoever comes after a hang finds the mode closed, and the app hears of it once",
          arguments: Latecomer.allCases)
    private func latecomer(_ latecomer: Latecomer) throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel
        let click = session.request(.click())
        if latecomer == .acceptedClick { #expect(kernel.armPointerEffect(click)) }
        stage.letPass(tooLong)
        #expect(try !latecomer.isInTime(in: session, click))
        #expect(kernel.runtimeHeartbeatWatchdogIsTripped() && !kernel.hasOpenMode())
        // The watchdog tells the app, so it hears of this too if it was not the first.
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .tripped)
        #expect(kernel.claimRuntimeHeartbeatWatchdogTrip() && !kernel.claimRuntimeHeartbeatWatchdogTrip())
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .inactive)
    }

    /// macOS can be slow to answer after the Mac wakes up.
    @Test("A drag does not begin if the limit passes while the kernel asks for the permission")
    func slowPermission() throws {
        let clock = Locked<UInt64>(0), permissionRead = Hook(), pointer = FakePointer()
        let session = try KernelSession(
            output: pointer, clock: clock, hasPermission: { permissionRead.pass(); return true })
        permissionRead.once { clock.value += tooLong.nanoseconds }
        #expect(try session.drag(.begin(button: .primary)).outcome == .rejected(.staleLease))
        #expect(pointer.events.isEmpty)
    }

    @Test("A hang during a click lets go of the button at once, also while macOS does not answer",
          arguments: [Latecomer.watchdog, .report])
    private func buttonIsDown(_ latecomer: Latecomer) throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel
        let click = session.request(.click()), isUp = Collector<Bool>()
        stage.pointer.once(.submitted, of: \.primitive.isPress) {
            stage.letPass(tooLong)
            #expect((try? latecomer.isInTime(in: session, click)) == false)
            kernel.drainPointerCleanupForTests()
            isUp.append(stage.pointer.heldButtons.isEmpty)
            #expect(!kernel.recoverRuntimeHeartbeatAfterExplicitRestart(), "macOS has not answered yet")
        }
        #expect(try session.start(click).first() == .failed(click, presses: 1))
        #expect(try isUp.first())
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
        #expect(kernel.recoverRuntimeHeartbeatAfterExplicitRestart())
    }

    // MARK: What is no hang

    @Test("While nothing is open, the app may be silent for any time")
    func nothingIsOpen() throws {
        let stage = KernelStage(), kernel = stage.kernel
        stage.letPass(.seconds(3600))
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .inactive && kernel.renewRuntimeHeartbeat())
        stage.letPass(.seconds(3600))
        try kernel.open(.grid)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .healthy)
    }

    @Test("After the click that closes a mode, the app may be silent for any time too")
    func afterTheClick() throws {
        let stage = KernelStage(), session = try stage.openSession()
        #expect(try session.perform(.click()).isComplete)
        stage.letPass(.seconds(3600))
        #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .inactive)
        try stage.kernel.open(.grid)
    }

    /// The answer of macOS about secure typing can take a while.
    @Test("The second of a mode begins when it is open, however long that took")
    func slowOpening() throws {
        let stage = KernelStage(), kernel = stage.kernel
        stage.duringSecureTypingRead.once { stage.letPass(.milliseconds(400)) }
        try kernel.open(.grid)
        stage.letPass(almostTooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .healthy)
    }

    @Test("Another mode in the place of the open one gives the app no more time")
    func changeOfTheMode() throws {
        let stage = KernelStage(), kernel = stage.kernel
        try kernel.open(.free)
        stage.letPass(almostTooLong)
        try kernel.open(.grid)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .healthy)
        stage.letPass(tooLong - almostTooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .tripped && !kernel.hasOpenMode())
    }

    @Test("A mode that has already closed for another reason did not hang", arguments: [
        SessionEnding.keyRecording, .quit, .notListening, .noPermission, .brokenKeyStream, .failOpen,
    ])
    func closedBefore(ending: SessionEnding) throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel
        ending.happen(on: stage)
        if ending == .noPermission { kernel.permissionDidRefresh() }
        stage.letPass(tooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .inactive)
        // The runtime may not have heard of the end yet.
        #expect(!kernel.armPointerEffect(session.request(.click())))
        #expect(!kernel.runtimeHeartbeatWatchdogIsTripped() && !kernel.claimRuntimeHeartbeatWatchdogTrip())
    }

    @Test("A mode that is refused was never open, so it did not hang")
    func refusedMode() {
        let stage = KernelStage(), kernel = stage.kernel
        stage.hasPermission.value = false
        #expect(kernel.openSession(.grid, .display, .testing) == nil)
        stage.letPass(tooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .inactive && !kernel.runtimeHeartbeatWatchdogIsTripped())
    }

    // MARK: After a hang

    @Test("After a hang, every key goes to the app in front, and nothing opens, until Arpino has started again")
    func untilTheRestart() throws {
        let stage = KernelStage(), kernel = stage.kernel
        try stage.hang()
        #expect(kernel.press("Space", [.shift, .command]) == .passThrough && kernel.release("Space") == .passThrough)
        // The kernel is running already, so this is no new start.
        kernel.start()
        #expect(kernel.openSession(.grid, .display, .testing) == nil && !kernel.renewRuntimeHeartbeat())

        #expect(kernel.recoverRuntimeHeartbeatAfterExplicitRestart() && kernel.renewRuntimeHeartbeat())
        try kernel.open(.grid)
        stage.letPass(almostTooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .healthy)
    }

    @Test("Arpino cannot start again while something stands in the way", arguments: Obstacle.allCases)
    private func obstacle(_ obstacle: Obstacle) throws {
        let stage = KernelStage()
        try obstacle.arise(on: stage)
        #expect(!stage.kernel.recoverRuntimeHeartbeatAfterExplicitRestart())
    }

    // MARK: What the person sees

    @Test("The overlay goes as soon as the app answers again, and the menu says once what happened",
          arguments: [false, true])
    func overlayAndMenu(watchdogIsFirst: Bool) {
        let stage = RuntimeStage(), runtime = stage.runtime
        stage.openGrid()
        stage.clock.value += tooLong.nanoseconds
        if watchdogIsFirst {
            #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .tripped)
            #expect(stage.frame != nil && stage.press("A") == .passThrough, "The keys are free before the overlay goes")
            runtime.runtimeHeartbeatWatchdogDidTrip()
        }
        #expect(!runtime.renewSafetyHeartbeat())
        runtime.runtimeHeartbeatWatchdogDidTrip()
        #expect(stage.frame == nil && stage.phase == .unavailable)
        #expect(stage.statuses.filter { $0 == .unavailable(.runtimeHeartbeatStalled) }.count == 1)
    }

    @Test("Only a return that begins after the hang starts Arpino again, and only with the permission")
    func returnAfterTheHang() {
        let stage = RuntimeStage(), runtime = stage.runtime, environment = stage.environment
        let earlier = runtime.issueExplicitRecoveryToken()
        stage.openGrid()
        stage.mainThreadHangs.value = true
        stage.advance(by: tooLong)
        stage.mainThreadHangs.value = false
        // Other settings or displays are no return, and an earlier one was meant for something else.
        runtime.replaceEnvironment(environment)
        runtime.replaceEnvironment(environment, explicitRecoveryToken: earlier)
        #expect(stage.phase == .unavailable)

        let token = runtime.issueExplicitRecoveryToken()
        runtime.replaceEnvironment(environment.with(\.capability.hasPermission, false), explicitRecoveryToken: token)
        #expect(stage.phase == .unavailable && stage.kernel.runtimeHeartbeatWatchdogIsTripped())
        runtime.replaceEnvironment(environment, explicitRecoveryToken: token)
        #expect(stage.phase == .ready && stage.status == .ready)
        stage.openGrid()
        #expect(stage.frame != nil)
    }

    @Test("The menu names the hang, also if the person pauses Arpino or locks the Mac before the app has heard of it",
          arguments: [false, true])
    func pauseOrLock(pause: Bool) {
        let stage = RuntimeStage(), runtime = stage.runtime
        stage.openGrid()
        stage.clock.value += tooLong.nanoseconds
        #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .tripped)
        if pause { runtime.setPaused(true) } else { runtime.handleSafetyFailure(.systemSessionUnavailable) }
        #expect(stage.status == .unavailable(.runtimeHeartbeatStalled))
        let count = stage.statuses.count
        runtime.runtimeHeartbeatWatchdogDidTrip()
        runtime.setPaused(false)
        #expect(stage.phase == .unavailable && stage.statuses.count == count)
    }

    // MARK: The pace of the watchdog

    /// At other times, its timers fire only every two seconds, to save energy.
    @Test("The watchdog is told when a mode opens and when it closes",
          arguments: [SessionEnding.failOpen, .silentRuntime])
    func pace(ending: SessionEnding) throws {
        let stage = KernelStage(), kernel = stage.kernel, modeIsOpen = Collector<Bool>()
        kernel.setRuntimeHeartbeatExposureObserver { modeIsOpen.append($0) }
        #expect(modeIsOpen.values == [false])
        _ = try stage.openSession()
        #expect(kernel.renewRuntimeHeartbeat() && kernel.runtimeHeartbeatWatchdogTick() == .healthy)
        #expect(modeIsOpen.values == [false, true])
        ending.happen(on: stage)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == (ending == .silentRuntime ? .tripped : .inactive))
        #expect(modeIsOpen.values == [false, true, false])
    }
}

// MARK: - Helpers

private let tooLong = Duration.seconds(1)
private let almostTooLong = tooLong - .nanoseconds(1)

private extension KernelStage {
    /// Opens the grid. Then the app hangs, and the watchdog closes the grid.
    func hang() throws {
        try kernel.open(.grid)
        letPass(tooLong)
        #expect(kernel.runtimeHeartbeatWatchdogTick() == .tripped)
    }
}

/// What can happen in Free Mode without the main thread.
private enum Activity: CaseIterable, Sendable {
    case key, move, scroll, drag

    func happen(in session: KernelSession) throws {
        switch self {
        case .key: session.kernel.tap("W")
        case .move:
            _ = try session.perform(.moveOnly(target: .somewhere), completionPolicy: .continueFreeModeSession)
        case .scroll:
            let up = PointerPixelScrollDelta(horizontal: 0, vertical: 8)
            _ = try session.perform(.scrollOnly(up), completionPolicy: .continueFreeModeSession)
        case .drag: _ = try session.drag(.move(owner: try session.pickUp(), target: .somewhere))
        }
    }
}

/// Someone who asks the kernel for something after the limit.
private enum Latecomer: CaseIterable, Sendable {
    case watchdog, report
    /// The runtime asks for a click, or starts a click that the kernel took before the hang.
    case click, acceptedClick

    func isInTime(in session: KernelSession, _ request: PointerEffectRequest) throws -> Bool {
        let kernel = session.kernel
        return switch self {
        case .watchdog: kernel.runtimeHeartbeatWatchdogTick() == .healthy
        case .report: kernel.renewRuntimeHeartbeat()
        case .click: kernel.armPointerEffect(request)
        case .acceptedClick: try kernel.startPointerEffect(request).first().isComplete
        }
    }
}

/// What can keep Arpino from starting again.
private enum Obstacle: CaseIterable, Sendable {
    case noPermission, buttonIsStillDown, modeIsOpen, quitting

    func arise(on stage: KernelStage) throws {
        switch self {
        case .noPermission:
            try stage.hang()
            stage.hasPermission.value = false
        case .buttonIsStillDown:
            stage.pointer.decide { $0.primitive.isRelease ? .isRefused : .arrives }
            #expect(try stage.openSession().perform(.click()).outcome == .cleanupUncertain)
        case .modeIsOpen: try stage.kernel.open(.grid)
        case .quitting: #expect(try stage.kernel.shutDown() == .safeToTerminate)
        }
    }
}
