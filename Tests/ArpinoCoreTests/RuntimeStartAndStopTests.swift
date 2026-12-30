import Testing
@testable import ArpinoCore

/// Arpino takes keys only while nothing is missing and nothing has failed. The rest of the time, every key goes to the
/// front app, and the menu says why.
@Suite("Start, pause, failures and quitting")
struct RuntimeStartAndStopTests {
    // MARK: What Arpino needs

    /// What Arpino needs and does not have.
    enum Missing: CaseIterable {
        case permission, display, both

        var environment: RuntimeEnvironment {
            var environment = RuntimeEnvironment.ready
            if self != .display { environment.capability.hasPermission = false }
            if self != .permission { environment.displaySnapshot = .noDisplay }
            return environment
        }

        /// Without the permission, a display would not help.
        var status: RuntimeStatus { .unavailable(self == .display ? .noDisplay : .noPermission) }
    }

    @Test("Without the permission or a display, Arpino waits for Resume, and the menu says what is missing",
          arguments: Missing.allCases)
    func start(without missing: Missing) {
        let statuses = Locked<[RuntimeStatus]>([])
        let runtime = AppRuntime(
            safetyKernel: SafetyKernel.withoutOutput(), overlayPresenter: RecordingOverlayPresenter(),
            statusHandler: { statuses.append($0) })
        runtime.start(environment: missing.environment)
        #expect(statuses.value == [missing.status] && !runtime.takesTheShortcut())

        runtime.replaceEnvironment(.ready)
        #expect(statuses.value == [missing.status], "What was missing is there, but nobody has pressed Resume")
        runtime.replaceEnvironment(.ready, explicitRecoveryToken: runtime.issueExplicitRecoveryToken())
        #expect(statuses.value == [missing.status, .ready] && runtime.takesTheShortcut())
    }

    @Test("If it is missing later, Arpino stops at once, or at the end of a pause",
          arguments: Missing.allCases, [true, false])
    func missingLater(_ missing: Missing, isPaused: Bool) {
        let stage = RuntimeStage(), runtime = stage.runtime
        runtime.setPaused(isPaused)
        runtime.replaceEnvironment(missing.environment)
        #expect(stage.status == (isPaused ? .paused : missing.status))
        runtime.setPaused(false)
        #expect(stage.status == missing.status)
    }

    @Test("Before its start, Arpino takes no key and answers no question of the app")
    func beforeTheStart() {
        let statuses = Locked<[RuntimeStatus]>([])
        let runtime = AppRuntime(
            safetyKernel: SafetyKernel.withoutOutput(), overlayPresenter: RecordingOverlayPresenter(),
            statusHandler: { statuses.append($0) })
        runtime.setPaused(true)
        #expect(runtime.issueInputStartToken() == nil && !runtime.adoptEnvironmentIfIdle(.newSettings))
        #expect(!runtime.replaceEnvironment(.ready) && !runtime.handleSafetyFailure(.permissionLost))
        #expect(!runtime.takesTheShortcut() && statuses.value.isEmpty)
        runtime.start(environment: .ready)
        #expect(statuses.value == [.ready])
    }

    // MARK: Pause

    @Test("During a pause every key goes to the front app, also after new displays. Then the shortcut works again")
    func pause() {
        let stage = RuntimeStage(), runtime = stage.runtime
        runtime.setPaused(true)
        #expect(!runtime.takesTheShortcut())
        runtime.replaceEnvironment(stage.environment.with(\.displaySnapshot, .twoDisplays))
        #expect(!runtime.takesTheShortcut() && stage.status == .paused)
        runtime.setPaused(false)
        #expect(stage.status == .ready)
        stage.openGrid()
        stage.tap("RightBracket")
        #expect(stage.frame?.geometry.display.id == 2)
    }

    @Test("If the screen locks during a pause, its end is not enough. Arpino then waits for Resume")
    func lockedScreenDuringAPause() {
        let stage = RuntimeStage(), runtime = stage.runtime
        runtime.setPaused(true)
        #expect(Failure.lockedScreen.happens(on: stage))
        runtime.setPaused(false)
        #expect(stage.status == Failure.lockedScreen.status)
        runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: runtime.issueExplicitRecoveryToken())
        #expect(stage.status == .ready)
    }

    @Test("The app reads no keys during a pause, so it is no failure if their stream ends then")
    func keyStreamDuringAPause() {
        let stage = RuntimeStage(), runtime = stage.runtime
        runtime.setPaused(true)
        #expect(!Failure.brokenKeyStream.happens(on: stage) && stage.status == .paused)
        runtime.setPaused(false)
        #expect(stage.status == .ready)
    }

    /// The app ends a pause with a new environment. It asks for nothing if something is missing or the app says so.
    @Test("If macOS refuses the release of a button during a pause, Arpino asks three times more at its end")
    func releaseAfterAPause() {
        let stage = DragKind.toggle.begin(), runtime = stage.runtime, tries = Locked(0)
        func pauseAndResume() {
            runtime.setPaused(true)
            stage.settle()
            #expect(stage.status == .paused && stage.pointer.heldButtons == [.primary])
            let before = tries.value
            for missing in Missing.allCases { runtime.replaceEnvironment(missing.environment) }
            runtime.replaceEnvironment(stage.environment, asksForRelease: false)
            stage.settle()
            #expect(tries.value == before && stage.pointer.heldButtons == [.primary])
            runtime.replaceEnvironment(stage.environment)
            stage.settle()
            let after = tries.value
            runtime.setPaused(false)
            stage.settle()
            #expect(tries.value == after)
        }
        stage.pointer.decide {
            guard $0.primitive.isRelease, tries.value < 9 else { return .arrives }
            tries.increment()
            return .isRefused
        }
        pauseAndResume()
        #expect(stage.status == .unavailable(.pointerReleaseUnconfirmed) && tries.value == 6)
        runtime.replaceEnvironment(stage.environment, asksForRelease: false)
        stage.settle()
        #expect(tries.value == 6)
        pauseAndResume()
        #expect(stage.status == .ready && stage.pointer.heldButtons.isEmpty)
    }

    // MARK: Failures

    /// What macOS takes away from Arpino.
    enum Failure: CaseIterable {
        case lostPermission, lockedScreen, brokenKeyStream, keyStreamWithoutPermission

        /// False if Arpino had stopped before.
        @discardableResult
        func happens(on stage: RuntimeStage) -> Bool {
            switch self {
            case .lostPermission: stage.runtime.handleSafetyFailure(.permissionLost)
            case .lockedScreen: stage.runtime.handleSafetyFailure(.systemSessionUnavailable)
            case .brokenKeyStream: stage.runtime.inputStreamDisconnected()
            case .keyStreamWithoutPermission: stage.runtime.inputStreamDisconnected(failure: .permissionLost)
            }
        }

        var status: RuntimeStatus {
            switch self {
            case .lostPermission, .keyStreamWithoutPermission: .unavailable(.permissionLost)
            case .lockedScreen: .unavailable(.systemSessionUnavailable)
            case .brokenKeyStream: .unavailable(.tapFailure)
            }
        }
    }

    @Test("After a failure, neither new displays nor the permission help, but only Resume. New settings count after it",
          arguments: Failure.allCases)
    func failure(_ failure: Failure) {
        let stage = RuntimeStage(), runtime = stage.runtime
        #expect(failure.happens(on: stage))
        #expect(runtime.adoptEnvironmentIfIdle(.newSettings))
        runtime.replaceEnvironment(.newSettings.with(\.displaySnapshot, .twoDisplays))
        runtime.setPaused(false)
        #expect(stage.statuses == [.ready, failure.status] && !runtime.takesTheShortcut())
        runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: runtime.issueExplicitRecoveryToken())
        #expect(stage.status == .ready && runtime.takesTheShortcut())
    }

    @Test("Arpino keeps the release of a key that it took. After a broken stream of keys, it no longer waits for one",
          arguments: Failure.allCases)
    func releaseOfAKey(after failure: Failure) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.press("A")
        failure.happens(on: stage)
        // The release may have come while nobody read the keys.
        let isBroken = failure == .brokenKeyStream || failure == .keyStreamWithoutPermission
        #expect(stage.release("A") == (isBroken ? .passThrough : .consume))
    }

    @Test("The menu keeps the first reason, whatever comes after it", arguments: Failure.allCases)
    func firstReason(_ failure: Failure) {
        let stage = RuntimeStage(), runtime = stage.runtime
        failure.happens(on: stage)
        for other in Failure.allCases { #expect(!other.happens(on: stage)) }
        runtime.setPaused(true)
        runtime.runtimeHeartbeatWatchdogDidTrip()
        runtime.replaceEnvironment(Missing.both.environment)
        #expect(stage.statuses == [.ready, failure.status])
    }

    // MARK: Resume, and listening to keys

    @Test("Until the person has given the permission, Resume changes nothing. Then nobody has to press it again")
    func resumeBeforeThePermission() {
        let stage = RuntimeStage(), runtime = stage.runtime
        Failure.lockedScreen.happens(on: stage)
        let resume = runtime.issueExplicitRecoveryToken()
        runtime.replaceEnvironment(Missing.permission.environment, explicitRecoveryToken: resume)
        #expect(stage.statuses == [.ready, Failure.lockedScreen.status])
        runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: resume)
        #expect(stage.statuses == [.ready, Failure.lockedScreen.status, .ready])
    }

    /// What can come while the app still prepares something that began with a token.
    enum Meanwhile: CaseIterable {
        case anotherResume, pause, shortPause, failure, quit

        func happens(on stage: RuntimeStage) {
            let runtime = stage.runtime
            switch self {
            case .anotherResume: _ = runtime.issueExplicitRecoveryToken()
            case .pause: runtime.setPaused(true)
            case .shortPause: [true, false].forEach(runtime.setPaused)
            case .failure: runtime.handleSafetyFailure(.permissionLost)
            case .quit: runtime.prepareForTermination { _ in }
            }
            stage.settle()
        }
    }

    @Test("While the app reads the permission for a Resume, something else can come. That Resume then no longer counts",
          arguments: Meanwhile.allCases)
    func lateResume(after meanwhile: Meanwhile) {
        let stage = RuntimeStage(), runtime = stage.runtime
        let resume = runtime.issueExplicitRecoveryToken()
        meanwhile.happens(on: stage)
        let statuses = stage.statuses
        let next = stage.environment.with(\.displaySnapshot, .twoDisplays)
        #expect(!runtime.replaceEnvironment(next, explicitRecoveryToken: resume) && stage.statuses == statuses)
    }

    @Test("Another failure ends a Resume too, even though the menu keeps the first reason")
    func resumeBeforeAnotherFailure() {
        let stage = RuntimeStage(), runtime = stage.runtime
        Failure.lockedScreen.happens(on: stage)
        let resume = runtime.issueExplicitRecoveryToken()
        Failure.lostPermission.happens(on: stage)
        #expect(!runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: resume))
        #expect(stage.statuses == [.ready, Failure.lockedScreen.status])
    }

    @Test("A pause ends a Resume too while Arpino is stopped already", arguments: [true, false])
    func resumeBeforeAPause(isPaused: Bool) {
        let stage = RuntimeStage(), runtime = stage.runtime
        if isPaused { runtime.setPaused(true) } else { Failure.lockedScreen.happens(on: stage) }
        let resume = runtime.issueExplicitRecoveryToken(), statuses = stage.statuses
        runtime.setPaused(true)
        #expect(!runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: resume))
        #expect(stage.statuses == statuses)
    }

    @Test("The app starts to listen to keys only if Arpino has stayed ready since the app decided that",
          arguments: Meanwhile.allCases)
    func lateListening(after meanwhile: Meanwhile) throws {
        let stage = RuntimeStage(), runtime = stage.runtime
        let start = try #require(runtime.issueInputStartToken()), listens = Locked(0)
        runtime.performIfInputStartPermitted(start) { listens.increment() }
        #expect(runtime.permitsInputStart(start) && listens.value == 1)
        meanwhile.happens(on: stage)
        runtime.performIfInputStartPermitted(start) { listens.increment() }
        #expect(!runtime.permitsInputStart(start) && listens.value == 1)
        // A new decision is possible only while Arpino is ready.
        #expect((runtime.issueInputStartToken() != nil) == (stage.phase == .ready))
    }

    @Test("The app does not start to listen while a mode is open. The menu can open Quick Mode without a key")
    func listeningDuringAMode() throws {
        let stage = RuntimeStage(), runtime = stage.runtime
        let start = try #require(runtime.issueInputStartToken())
        stage.openGrid()
        #expect(!runtime.permitsInputStart(start) && runtime.issueInputStartToken() == nil)
    }

    // MARK: New settings

    @Test("Without an open mode, new settings count from the next key on, or after the pause", arguments: [true, false])
    func newSettings(isPaused: Bool) {
        let stage = RuntimeStage(), runtime = stage.runtime
        let shortcut = KeyChord(physicalKey: "7", modifiers: [.control, .option])
        runtime.setPaused(isPaused)
        #expect(runtime.adoptEnvironmentIfIdle(.newSettings.with(\.settings.shortcuts.grid, .press(shortcut))))
        #expect(stage.statuses == (isPaused ? [.ready, .paused] : [.ready]))
        runtime.setPaused(false)
        #expect(!runtime.takesTheShortcut() && stage.press("7", [.control, .option]) == .consume)
        #expect(stage.status == .modeOpen)
    }

    /// When new settings have to wait.
    enum Obstacle: CaseIterable {
        case openMode, windowIsSearched, quit

        func arise(on stage: RuntimeStage) {
            switch self {
            case .openMode: stage.openGrid()
            case .windowIsSearched:
                stage.openGrid()
                stage.openGrid()
            case .quit: stage.runtime.prepareForTermination { _ in }
            }
            stage.settle()
        }
    }

    @Test("New settings never interrupt a mode, also while its window is still searched", arguments: Obstacle.allCases)
    func settingsWait(for obstacle: Obstacle) {
        let stage = RuntimeStage()
        obstacle.arise(on: stage)
        let frame = stage.frame, statuses = stage.statuses
        #expect(!stage.runtime.adoptEnvironmentIfIdle(.newSettings))
        #expect(stage.frame == frame && stage.statuses == statuses)
        #expect(stage.windows.all.allSatisfy { $0.isRunning })
    }

    @Test("New settings cannot take away the permission or the last display", arguments: Missing.allCases)
    func refusedEnvironment(_ missing: Missing) {
        let runtime = RuntimeStage().runtime
        #expect(!runtime.adoptEnvironmentIfIdle(missing.environment.with(\.configurationGeneration, 8)))
        #expect(runtime.snapshot.phase == .ready && runtime.takesTheShortcut())
    }

    // MARK: Quitting

    @Test("When Arpino quits, the mode closes, and nothing opens any more, whatever else comes")
    func quit() {
        let stage = RuntimeStage(), runtime = stage.runtime, answers = Collector<SafetyKernelShutdownResult>()
        stage.openGrid()
        runtime.prepareForTermination { answers.append($0) }
        stage.settle()
        #expect(stage.frame == nil && stage.status == .quitting && answers.values == [.safeToTerminate])

        runtime.start(environment: stage.environment)
        runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: runtime.issueExplicitRecoveryToken())
        for failure in Failure.allCases { #expect(!failure.happens(on: stage)) }
        [true, false].forEach(runtime.setPaused)
        runtime.runtimeHeartbeatWatchdogDidTrip()
        #expect(!runtime.takesTheShortcut())
        // macOS can ask a second time.
        runtime.prepareForTermination { answers.append($0) }
        stage.settle()
        #expect(answers.values == [.safeToTerminate, .safeToTerminate])
        #expect(stage.statuses == [.ready, .modeOpen, .quitting])
    }

    @Test("While a button may still be down, the app hears that it must not quit")
    func quitWithAButtonDown() {
        let stage = DragKind.toggle.begin(), answers = Collector<SafetyKernelShutdownResult>()
        stage.pointer.decide { $0.primitive.isRelease ? .isRefused : .arrives }
        stage.runtime.prepareForTermination { answers.append($0) }
        stage.settle()
        #expect(answers.values == [.unsafeToTerminate] && stage.status == .quitting)
    }

    @Test("If the app lets go of the runtime while a grid is open or waits for its window, the keyboard is free",
          arguments: [true, false])
    func runtimeGoesAway(gridIsOpen: Bool) throws {
        var stage: RuntimeStage? = RuntimeStage(isGuided: true)
        let (kernel, windows, guided) = try #require(stage.map { ($0.kernel, $0.windows, $0.guided) })
        stage?.openGrid()
        if gridIsOpen { stage?.tap("A", "Y", "H") } else { stage?.openGrid() }
        #expect(windows.all.count + guided.running.count == 1)
        weak let runtime = stage?.runtime
        stage = nil
        #expect(runtime == nil && kernel.observeInput(.down("A")).routing == .passThrough)
        #expect(windows.all.allSatisfy { $0.isCancelled })
        #expect(guided.searches.allSatisfy { guided.endedAttempts.contains($0.query.attempt) })
        for search in windows.all { #expect(!search.find().isCurrent) }
    }
}

// MARK: - Helpers

private extension RuntimeEnvironment {
    /// The person has saved the settings file once more.
    static let newSettings = ready.with(\.configurationGeneration, 8)
}

private extension AppRuntime {
    /// The person presses the shortcut of the grid and lets go of it. False if the front app gets it.
    func takesTheShortcut() -> Bool {
        defer { _ = handleKey(.shortcutUp) }
        return handleKey(.shortcutDown) == .consume
    }
}
