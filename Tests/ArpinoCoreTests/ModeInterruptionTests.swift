import Testing
@testable import ArpinoCore

/// The person, macOS and the app itself can close a mode at any moment. No event of the mouse is on its way in these
/// tests, but searches, checks, timers and frames are. All of them come too late then.
@Suite("Whatever closes an open mode")
struct ModeInterruptionTests {
    // MARK: What is on its way

    @Test("Whatever closes a mode ends its searches too, and what still comes of them changes nothing",
          arguments: Moment.all, Ending.allCases)
    func ending(at moment: Moment, by ending: Ending) throws {
        let scene = try Scene(moment), stage = scene.stage
        let events = stage.pointer.events
        // A key that goes elsewhere takes the click back, and then the menu says so.
        let status = moment.clickIsOnItsWay && ending == .appSwitcher
            ? .modeClosed(.clickCancelledByKey) : ending.status
        ending.happens(on: stage)
        #expect(stage.frame == nil && stage.status == status)
        scene.expectNothingIsSearched()

        try scene.everythingArrives()
        #expect(stage.frame == nil && stage.status == status && stage.pointer.events == events)
        #expect(stage.press("S") == .passThrough, "The keys belong to the front app again")
    }

    @Test("What is too late does not touch the next mode either",
          arguments: Moment.all, [Ending.escape, .password, .newSettings, .pause, .keyRecording, .lockedScreen])
    func nextMode(after moment: Moment, endedBy ending: Ending) throws {
        let scene = try Scene(moment), stage = scene.stage
        ending.happens(on: stage)
        for key in stage.heldKeys.value { stage.release(key) }
        ending.isOver(on: stage)
        stage.screen.answerAtOnce()
        stage.openGrid()
        stage.tap("A")
        let frame = stage.frame, events = stage.pointer.events
        #expect(frame?.stage == .rowSelected)

        try scene.everythingArrives()
        #expect(stage.frame == frame && stage.pointer.events == events)
    }

    @Test("A frame that gets to the overlay only after the mode has closed does not appear", arguments: Ending.allCases)
    func lateFrame(ending: Ending) {
        let stage = RuntimeStage()
        stage.screen.beforePresent.once { ending.happens(on: stage) }
        stage.openGrid()
        #expect(stage.screen.beforePresent.runs == 1 && stage.frame == nil && stage.screen.frames.isEmpty)
    }

    @Test("If the person turns Pointer Actions off, the grid closes, and the next one says that it does not click")
    func pointerActionsOff() {
        let stage = RuntimeStage()
        stage.openGrid()
        #expect(stage.frame?.statusFragments.contains(.clicksOff) == false)
        stage.runtime.replaceEnvironment(stage.environment.with(\.capability.clicksAreOn, false))
        #expect(stage.frame == nil && stage.status == .ready)
        stage.openGrid()
        #expect(stage.frame?.statusFragments.contains(.clicksOff) == true)
    }

    /// What the person types next belongs there.
    @Test("Command-Tab and the top row keys for Spotlight, Apps and dictation close every mode, and go to macOS",
          arguments: [SessionMode.grid, .quick, .free], [
              .down("Tab", [.command]), .down("Tab", [.command, .shift]),
              .down("Spotlight"), .down("Launchpad"), .down("Dictation"),
          ] as [KeyEvent])
    func goingElsewhere(mode: SessionMode, key: KeyEvent) throws {
        let stage = try stage(in: mode)
        #expect(stage.send(key) == .passThrough && stage.frame == nil)
        #expect(stage.release(key.physicalKey, key.modifiers) == .passThrough)
        stage.expectAtRest()
        #expect(stage.status == .ready && stage.press("A") == .passThrough, "the next key goes there too")
    }

    /// The grid can choose a window in Mission Control, and a focus has nothing to do with the open mode.
    @Test("The keys for Mission Control and for a focus go to macOS too, but the mode stays open",
          arguments: [SessionMode.grid, .quick, .free], ["MissionControl", "Focus"])
    func otherKeysOfMacOS(mode: SessionMode, key: String) throws {
        let stage = try stage(in: mode)
        #expect(stage.press(key) == .passThrough && stage.release(key) == .passThrough)
        #expect(stage.frame != nil && stage.status == .modeOpen)
    }

    private func stage(in mode: SessionMode) throws -> RuntimeStage {
        let stage = RuntimeStage()
        switch mode {
        case .grid: stage.openGrid()
        case .quick: try stage.beginQuickMode()
        case .free: stage.openFreeMode()
        }
        #expect(stage.frame != nil)
        return stage
    }

    /// macOS does not say when a password field gets the keyboard. The app looks ten times a second, and each key looks
    /// too, because it can be a part of the password.
    @Test("The next key closes a mode once a password field has the keyboard", arguments: [
        SessionMode.grid, .quick, .free,
    ], [
        .down("A"), .down("Escape"), .repeated("A"), .up("A"), .down("F5"),
    ] as [KeyEvent])
    func keyBesideAPassword(mode: SessionMode, key: KeyEvent) throws {
        let stage = try stage(in: mode)
        stage.secureTypingIsOn.value = true
        stage.send(key)
        #expect(stage.frame == nil && stage.pointer.requests.isEmpty)
        stage.secureTypingIsOn.value = false
        stage.expectAtRest()
    }

    /// It would count later, when the password field may be done.
    @Test("That is also true for a key that must wait for something else", arguments: [true, false])
    func waitingKeyBesideAPassword(windowIsSearched: Bool) throws {
        let stage = RuntimeStage(.steady), typing = { @Sendable (keys: [String]) in
            stage.secureTypingIsOn.value = true
            for key in keys { stage.typeMeanwhile(key) }
            stage.secureTypingIsOn.value = false
        }
        if windowIsSearched {
            stage.openGrid()
            stage.openGrid()
            typing(["A", "Space"])
            try stage.windows.latest().find()
        } else {
            // The button waits until the pointer is where the arrow key has sent it.
            stage.openFreeMode()
            stage.pointer.once(.preparing, of: \.primitive.isMove) { typing(["Space"]) }
            stage.tap("ArrowRight")
        }
        stage.settle()
        #expect(stage.frame == nil && !stage.pointer.primitives.contains { $0.isPress })
        stage.expectAtRest()
    }

    // MARK: In which order

    @Test("First the keyboard is free, then the overlay goes, and only then the menu says why",
          arguments: Ending.allCases)
    func order(ending: Ending) {
        let stage = RuntimeStage(), nextKey = Locked<KeyRouting?>(nil)
        stage.openGrid()
        stage.tap("A")
        let statuses = stage.statuses
        stage.screen.beforeHide.once {
            nextKey.value = stage.meanwhile(.down("J"))
            #expect(stage.frame != nil && stage.statuses == statuses)
        }
        ending.happens(on: stage)
        #expect(nextKey.value == .passThrough && stage.frame == nil)
        #expect(stage.statuses == statuses + [ending.status])
    }

    @Test("If Arpino fails while the overlay of a closed mode is being hidden, the menu says only that",
          arguments: [Ending.escape, .mouseClick, .pause, .newSettings, .password])
    func newerStatus(after ending: Ending) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.screen.beforeHide.once { stage.runtime.handleSafetyFailure(.systemSessionUnavailable) }
        ending.happens(on: stage)
        #expect(stage.statuses == [.ready, .modeOpen, .unavailable(.systemSessionUnavailable)])
    }

    @Test("The overlay does not wait for the menu, but the menu hears of everything in order")
    func slowMenu() {
        let menu = PausePoint(), overlay = PausePoint(), statuses = Collector<RuntimeStatus>()
        let screen = RecordingOverlayPresenter()
        let runtime = AppRuntime(
            safetyKernel: SafetyKernel.withoutOutput(), overlayPresenter: screen,
            statusHandler: { status in
                if status == .modeOpen { menu.stop() }
                statuses.append(status)
            })
        runtime.start(environment: .ready)
        screen.holdAnswers()
        _ = runtime.handleKey(.shortcutDown)
        // The overlay answers on the main thread of the app, and the menu takes long there.
        _ = onAnotherThread { screen.answerAll() }
        #expect(menu.waitUntilReached())
        screen.beforeHide.once { overlay.stop() }
        _ = onAnotherThread { runtime.press("Escape") }
        #expect(overlay.waitUntilReached() && statuses.values == [.ready])
        overlay.resume()
        menu.resume()
        #expect(statuses.waitForCount(3) && statuses.values == [.ready, .modeOpen, .ready])
    }

    // MARK: After a hang

    @Test("If the app has hung, the menu names the hang, whatever else closes the mode then",
          arguments: Ending.allCases.filter { $0 != .escape && $0 != .quit })
    func hang(then ending: Ending) {
        let stage = RuntimeStage()
        stage.openGrid()
        // Longer than the second that the app may be silent. The watchdog frees the keyboard, and the app has not heard
        // of that yet. Until then, Escape goes to the front app too.
        stage.clock.advance(by: Duration.milliseconds(1_100).nanoseconds)
        #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .tripped && stage.press("Escape") == .passThrough)
        ending.happens(on: stage)
        stage.runtime.runtimeHeartbeatWatchdogDidTrip()
        #expect(stage.frame == nil && stage.statuses == [.ready, .modeOpen, .unavailable(.runtimeHeartbeatStalled)])
    }

    @Test("If the person resumes before the app hears of its hang, that late report closes nothing")
    func lateReportOfAHang() {
        let stage = RuntimeStage(), runtime = stage.runtime
        stage.openGrid()
        stage.clock.advance(by: Duration.milliseconds(1_100).nanoseconds)
        #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .tripped)
        // The report waits for the main thread too, but behind the menu.
        runtime.setPaused(true)
        let resume = runtime.issueExplicitRecoveryToken()
        #expect(runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: resume))
        stage.openGrid()
        runtime.runtimeHeartbeatWatchdogDidTrip()
        #expect(stage.frame != nil && stage.status == .modeOpen)
    }
}

// MARK: - Endings

extension ModeInterruptionTests {
    /// Everything that closes any mode, except a hang of the app.
    enum Ending: CaseIterable {
        // The person.
        case escape, mouseClick, appSwitcher, pause, keyRecording, quit
        // The app reads its files, or macOS reports something.
        case newSettings, otherDisplays, password, lostPermission, lockedScreen, brokenKeyStream

        func happens(on stage: RuntimeStage) {
            let runtime = stage.runtime
            switch self {
            case .escape: stage.press("Escape")
            case .mouseClick: runtime.mouseButtonPressed()
            case .appSwitcher: #expect(stage.press("Tab", [.command]) == .passThrough)
            case .pause: runtime.setPaused(true)
            case .keyRecording: runtime.setKeyRecording(true)
            case .quit: runtime.prepareForTermination { _ in }
            case .newSettings: runtime.replaceEnvironment(stage.environment.with(\.configurationGeneration, 8))
            case .otherDisplays: runtime.replaceEnvironment(stage.environment.with(\.displaySnapshot, .twoDisplays))
            case .password:
                stage.secureTypingIsOn.value = true
                runtime.protectedInputDidBegin()
            case .lostPermission:
                stage.hasPermission.value = false
                runtime.handleSafetyFailure(.permissionLost)
            case .lockedScreen: runtime.handleSafetyFailure(.systemSessionUnavailable)
            case .brokenKeyStream: runtime.inputStreamDisconnected()
            }
            stage.settle()
        }

        /// What the menu says then.
        var status: RuntimeStatus {
            switch self {
            case .escape, .mouseClick, .appSwitcher, .keyRecording, .newSettings, .otherDisplays, .password: .ready
            case .pause: .paused
            case .quit: .quitting
            case .lostPermission: .unavailable(.permissionLost)
            case .lockedScreen: .unavailable(.systemSessionUnavailable)
            case .brokenKeyStream: .unavailable(.tapFailure)
            }
        }

        /// The person or macOS makes a new mode possible.
        func isOver(on stage: RuntimeStage) {
            let runtime = stage.runtime
            switch self {
            case .password: stage.secureTypingIsOn.value = false
            case .pause: runtime.setPaused(false)
            case .keyRecording: runtime.setKeyRecording(false)
            case .lockedScreen:
                let resume = runtime.issueExplicitRecoveryToken()
                runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: resume)
            default: break
            }
        }
    }
}

// MARK: - Moments

extension ModeInterruptionTests {
    /// Where a mode is when it closes, and what the person has done to get there.
    struct Moment: CustomTestStringConvertible, Sendable {
        let testDescription: String
        var isGuided = false
        /// The key of a click is up again, and only the last look is not done yet.
        var clickIsOnItsWay = false
        let begin: @Sendable (RuntimeStage, ManualWindow) throws -> Void

        static let all = grid + windowGrid + guided + quickMode

        private static let grid = [
            Moment(testDescription: "The first frame is not on screen yet") { stage, _ in
                stage.holdFrames()
                stage.openGrid()
            },
            Moment(testDescription: "A row is chosen, and its key is still down") { stage, _ in
                stage.openGrid()
                stage.press("A")
            },
            Moment(testDescription: "A click key is down") { stage, _ in
                stage.openGrid()
                stage.tap("A")
                stage.press("Space")
            },
            Moment(testDescription: "The last letter is down") { stage, _ in
                stage.openGrid()
                stage.tap("A", "Y")
                stage.press("H")
            },
            Moment(testDescription: "The last letter is down, and an arrow key has moved the spot") { stage, _ in
                stage.openGrid()
                stage.tap("A", "Y")
                stage.press("H")
                stage.tap("ArrowRight")
                #expect(stage.frame?.nudge != nil)
            },
            Moment(testDescription: "A click key is down, and W, A, S and D nudge") { stage, _ in
                stage.openGrid()
                stage.tap("A")
                stage.press("Space")
                stage.advance(by: .milliseconds(180))
                #expect(stage.frame?.nudge != nil)
            },
            Moment(testDescription: "Continuous Grid") { stage, _ in
                stage.openGrid()
                stage.tap("B", "A")
            },
            Moment(testDescription: "The repeat key shows the last click") { stage, _ in
                stage.openGrid()
                stage.tap("B", "A", "Space")
                stage.press("Tab")
                #expect(stage.frame?.gridRepeat != nil)
            },
            Moment(testDescription: "Free Mode") { stage, _ in stage.openFreeMode() },
        ]

        private static let windowGrid = [
            Moment(testDescription: "The front window is searched for its grid") { stage, _ in
                stage.openGrid()
                stage.openGrid()
            },
            Moment(testDescription: "The grid of a window") { stage, window in
                try stage.openWindowGrid(in: window)
                stage.tap("A")
            },
            Moment(testDescription: "Is the window on top at the spot?", clickIsOnItsWay: true) { stage, window in
                try stage.openWindowGrid(in: window)
                stage.tap("A", "A", "A")
                #expect(window.isAsked)
            },
        ]

        private static let guided = [
            Moment(testDescription: "Guided searches near the spot", isGuided: true) { stage, _ in
                stage.openGrid()
                stage.tap("A", "Y", "H")
            },
            Moment(testDescription: "A click key is down on what Guided suggests", isGuided: true) { stage, _ in
                stage.openGrid()
                stage.tap("A", "Y", "H")
                try stage.findButton()
                stage.press("Space")
            },
            Moment(
                testDescription: "Is the suggested control still there?", isGuided: true, clickIsOnItsWay: true
            ) { stage, _ in
                stage.openGrid()
                stage.tap("A", "Y", "H")
                try stage.findButton()
                stage.tap("Space")
                #expect(stage.guided.checks.count == 1)
            },
            Moment(testDescription: "Guided searches the cell", isGuided: true) { stage, _ in
                stage.openGrid()
                stage.tap("A", "Y")
            },
            Moment(testDescription: "The pointer is about to go to the only control", isGuided: true) { stage, _ in
                stage.openGrid()
                stage.tap("A", "Y")
                try stage.findButton()
                #expect(stage.guided.checks.count == 1)
            },
        ]

        private static let quickMode = [
            Moment(testDescription: "The front window is searched for Quick Mode") { stage, _ in
                stage.press("Space", [.control, .shift, .command])
            },
            Moment(testDescription: "The controls of the window are searched") { stage, window in
                try stage.beginQuickMode(in: window)
            },
            Moment(testDescription: "A click key is down on a label") { stage, window in
                try stage.openQuickMode(.named, in: window)
                stage.tap("A")
                stage.press("Space")
            },
            Moment(testDescription: "A name is typed") { stage, window in
                try stage.openQuickMode(.named, in: window)
                stage.tap("Slash", "C")
            },
            Moment(testDescription: "Is the control of the label there?", clickIsOnItsWay: true) { stage, window in
                try stage.openQuickMode(.named, in: window)
                stage.tap("A", "Space")
                #expect(stage.controls.checks.count == 1)
            },
            Moment(testDescription: "Is it there, now that the pointer is?", clickIsOnItsWay: true) { stage, window in
                stage.controls.looks.holdLastLooks()
                try stage.openQuickMode(.named, in: window)
                stage.tap("A", "Space")
                try stage.confirmControl()
                #expect(stage.controls.checks.count == 2)
            },
        ]
    }

    /// A mode at such a moment, and everything that is still on its way there.
    struct Scene {
        let stage: RuntimeStage
        private let window = ManualWindow()
        private let timers: [@Sendable () -> Void]

        init(_ moment: Moment) throws {
            stage = RuntimeStage(try .testing(["nudge.wasd": true]), isGuided: moment.isGuided)
            stage.guided.holdCellSearches()
            window.holdAnswers()
            try moment.begin(stage, window)
            let isWaiting = stage.windows.all.contains(where: \.isRunning)
            try #require(stage.frame != nil || isWaiting, "A mode is open, or it waits for its window")
            // From here on, they are late.
            timers = [stage.timers.nudge, stage.timers.limits, stage.timers.steps, stage.timers.heldKeys].flatMap {
                timers in (0..<timers.delays.count).compactMap { _ in timers.takeNext() }
            }
        }

        /// The app has nothing left to do for the mode.
        func expectNothingIsSearched(sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(stage.windows.all.allSatisfy { $0.isCancelled }, sourceLocation: sourceLocation)
            let quickSessions = stage.controls.searches.map(\.session)
            #expect(quickSessions.allSatisfy(stage.controls.endedSessions.contains), sourceLocation: sourceLocation)
            #expect(stage.guided.running.isEmpty, sourceLocation: sourceLocation)
        }

        /// All timers fire, and every question to the app, to macOS and to the overlay has an answer that would let the
        /// mode go on.
        func everythingArrives(sourceLocation: SourceLocation = #_sourceLocation) throws {
            for timer in timers { timer() }
            stage.screen.answerAll()
            for search in stage.windows.all { search.find(window) }
            // Arpino has let go of the window, or does that now.
            #expect(stage.windows.all.isEmpty || !window.isCurrent, sourceLocation: sourceLocation)
            while window.isAsked { window.confirm() }
            for search in stage.controls.searches { try search.find(.named) }
            for check in stage.controls.checks { check.confirm() }
            for search in stage.guided.searches + stage.guided.cellSearches { search.findButton() }
            for check in stage.guided.checks { check.confirm() }
            stage.settle()
        }
    }
}
