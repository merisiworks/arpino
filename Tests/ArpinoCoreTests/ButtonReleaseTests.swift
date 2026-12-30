import Testing
@testable import ArpinoCore

/// A mouse button that stays down makes a Mac almost unusable. So every button that the kernel presses comes up again,
/// also if macOS refuses an event, or if the mode closes in the middle of a click. Until then, nothing else begins.
@Suite("Every button comes up again")
struct ButtonReleaseTests {
    // MARK: When macOS refuses an event

    @Test("If an event of a click is lost, the click stops, and only its own button goes up",
          arguments: PointerButton.allCases, 0...2)
    func lostEvent(button: PointerButton, index: Int) throws {
        let pointer = FakePointer(), plan = PointerEffectPlan.moveAndClick(target: .somewhere, button: button)
        let session = try KernelSession(output: pointer, freeMode: false)
        pointer.decide { !$0.isCleanup && $0.primitive == plan.primitives[index] ? .isRefused : .arrives }
        let request = session.request(plan)
        #expect(try session.start(request).first() == .failed(
            request, presses: index == 2 ? 1 : 0, moveHasFailed: index == 0))
        #expect(pointer.primitives == plan.primitives.prefix(index) + (index == 2 ? [.buttonUp(button)] : []))
        #expect(!session.kernel.hasOpenMode())
    }

    @Test("The kernel tries again until the release arrives, and only then the runtime hears of the end",
          arguments: [1, 2, 3])
    func triesAgain(refusals: Int) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        let tries = pointer.refuseReleases(refusals)
        let request = session.request(.click())
        #expect(try session.start(request).first() == .failed(request, presses: 1))
        #expect(tries.value == refusals + 1 && pointer.heldButtons.isEmpty)
        try session.reopen()
    }

    @Test("If the release never arrives, the runtime hears that the button may still be down, and nothing opens",
          arguments: Act.allCases, [FakePointer.Outcome.isRefused, .isUnconfirmed(arrived: false)])
    private func staysDown(_ act: Act, _ outcome: FakePointer.Outcome) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        pointer.decide { $0.primitive.isRelease ? outcome : .arrives }
        #expect(try act.endsUncertain(in: session))
        #expect(pointer.heldButtons == [.primary] && !kernel.pointerReleaseDebtIsSettled)
        #expect(throws: SessionRefused.self) { try session.reopen() }
        #expect(!kernel.armPointerEffect(session.request(.click())))
        #expect(try session.drag(.begin(button: .secondary)).outcome == .rejected(.invalidRequest))
        #expect(pointer.primitives == [.buttonDown(.primary)])
    }

    /// Two of these tries fail too.
    @Test("The kernel tries again to release a button at each of these moments. The runtime gets no second answer",
          arguments: Moment.allCases)
    private func triesLater(_ moment: Moment) throws {
        let click = try StuckClick(refusals: 6), kernel = click.kernel, confirmations = Collector<Bool>()
        kernel.setPointerReleaseConfirmationObserver { confirmations.append(true) }
        moment.happen(on: click.stage)
        #expect(try confirmations.first() && kernel.pointerReleaseDebtIsSettled)
        #expect(click.pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
        kernel.drainPointerCleanupForTests()
        kernel.drainPointerAcknowledgementsForTests()
        #expect(click.answers.values.count == 1 && confirmations.values.count == 1)
    }

    @Test("When the kernel tries again to release a button, it does so three times, not forever",
          arguments: Moment.allCases)
    private func triesThreeTimes(_ moment: Moment) throws {
        let click = try StuckClick()
        for round in 1...2 {
            moment.happen(on: click.stage)
            click.kernel.drainPointerCleanupForTests()
            #expect(click.tries.value == 4 + 3 * round)
        }
    }

    /// Releases without end would disturb the person, who can hold a button of the mouse by then.
    @Test("If nobody has done anything, the kernel does not try once more", arguments: [
        SessionEnding.keyRecording, .notListening, .newSettings, .brokenKeyStream, .failOpen,
    ])
    func triesNoMore(ending: SessionEnding) throws {
        let click = try StuckClick()
        ending.happen(on: click.stage)
        click.kernel.drainPointerCleanupForTests()
        #expect(click.tries.value == 4 && !click.kernel.pointerReleaseDebtIsSettled)
    }

    /// macOS takes long for a release, and an impatient person presses Escape once more.
    @Test("If the person does something while the kernel tries, it has three tries from there on",
          arguments: [true, false])
    func triesDuringTheTries(theLastOneArrives: Bool) throws {
        let click = try StuckClick(), kernel = click.kernel, pause = PausePoint(), tries = Locked(0)
        click.pointer.decide { _ in
            let number = tries.update { $0 += 1; return $0 }
            if number == 2 { pause.stop() }
            return number == 4 && theLastOneArrives ? .arrives : .isRefused
        }
        kernel.tap("Escape")
        #expect(pause.waitUntilReached())
        kernel.tap("Escape")
        pause.resume()
        kernel.drainPointerCleanupForTests()
        #expect(tries.value == 4 && kernel.pointerReleaseDebtIsSettled == theLastOneArrives)
    }

    @Test("If a mode ends while a drag holds the button, the kernel also tries three times and then stops", arguments: [
        SessionEnding.escape, .otherMode, .keyRecording, .notListening, .newSettings, .silentRuntime, .brokenKeyStream,
        .failOpen,
    ])
    func triesThreeTimesAfterADrag(ending: SessionEnding) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        _ = try session.pickUp()
        let tries = stage.pointer.refuseReleases(.max)
        ending.happen(on: stage)
        if ending == .silentRuntime { #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .tripped) }
        #expect(!session.allButtonsAreUp() && tries.value == 3)
    }

    /// macOS gets each release, but confirms none. The end of the press also begins a cleanup.
    @Test("If a mode ends while its press is on its way, the kernel posts three releases in all, and then stops",
          arguments: Act.allCases)
    private func triesThreeTimesAfterAPress(_ act: Act) throws {
        let pointer = FakePointer(), releases = Locked(0)
        let session = try KernelSession(output: pointer), kernel = session.kernel
        pointer.decide { event in
            guard event.primitive.isRelease else { return .arrives }
            releases.increment()
            return .isUnconfirmed(arrived: false)
        }
        pointer.once(.submitted, of: \.primitive.isPress) {
            kernel.forceFailOpen()
            kernel.drainPointerCleanupForTests()
        }
        switch act {
        case .click: #expect(try session.perform(.click()).outcome == .cleanupUncertain)
        case .drag: #expect(try session.drag(.begin(button: .primary)).outcome == .cleanupUncertain)
        }
        #expect(releases.value == 3)
    }

    // MARK: When the mode closes during a click

    @Test("If the mode closes while the release is on its way, the button goes up at once", arguments: [
        SessionEnding.keyRecording, .quit, .otherMode, .notListening, .newSettings, .brokenKeyStream, .failOpen,
    ])
    func doesNotWait(ending: SessionEnding) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        let step = PointerEffectPlan.moveOnly(target: .somewhere), isUp = Collector<Bool>()
        #expect(try session.perform(step, completionPolicy: .continueFreeModeSession).isComplete)
        stage.pointer.once(.preparing, of: \.primitive.isRelease) {
            ending.happen(on: stage)
            stage.kernel.drainPointerCleanupForTests()
            isUp.append(stage.pointer.heldButtons.isEmpty)
        }
        let request = session.request(.click())
        #expect(try session.start(request).first() == .failed(request, presses: 1))
        #expect(try isUp.first())
        #expect(stage.pointer.primitives == [.move(to: .somewhere), .buttonDown(.primary), .buttonUp(.primary)])
    }

    @Test("Nothing opens while the press of an ended mode is on its way, because its button may be down already",
          arguments: [SessionEnding.otherMode, .brokenKeyStream, .failOpen])
    func pressOnItsWay(ending: SessionEnding) throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel, pause = PausePoint()
        stage.pointer.once(.posted, of: \.primitive.isPress) { pause.stop() }
        let request = session.request(.click()), answers = try session.start(request)
        #expect(pause.waitUntilReached())
        ending.happen(on: stage)
        #expect(!kernel.pointerReleaseDebtIsSettled)
        #expect(throws: SessionRefused.self) { try session.reopen() }

        pause.resume()
        #expect(try answers.first() == .failed(request, presses: 1))
        kernel.drainPointerCleanupForTests()
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
        try session.reopen()
    }

    /// macOS has the press and can take a while to confirm it. The app hears that the button is up again.
    @Test("The button of an ended mode goes up as soon as macOS has its press, not only when macOS has confirmed it",
          arguments: Act.allCases)
    private func pressOfAnEndedMode(_ act: Act) throws {
        let pointer = FakePointer(), confirmations = Collector<Bool>(), isUp = Collector<Bool>()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        kernel.setPointerReleaseConfirmationObserver { confirmations.append(true) }
        pointer.once(.posted, of: \.primitive.isPress) { kernel.forceFailOpen() }
        pointer.once(.submitted, of: \.primitive.isPress) {
            kernel.drainPointerCleanupForTests()
            isUp.append(pointer.heldButtons.isEmpty)
        }
        switch act {
        case .click: #expect(try session.perform(.click()).outcome == .failedAndCleaned)
        case .drag: #expect(try session.drag(.begin(button: .primary)).outcome == .failedAndCleaned)
        }
        #expect(try isUp.first() && confirmations.first())
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)] && pointer.needlessCleanups == 0)
    }

    /// The runtime ends the drag here, and then the mode of the drag.
    @Test("If the Mac locks during a drag, the button goes up once, and Arpino waits for a Resume")
    func lockedMac() {
        let stage = RuntimeStage(), runtime = stage.runtime
        stage.openGrid()
        stage.tap("U", "A", "Y", "H", "U")
        #expect(stage.pointer.heldButtons == [.primary])
        #expect(runtime.handleSafetyFailure(.systemSessionUnavailable))
        #expect(!runtime.handleSafetyFailure(.systemSessionUnavailable), "macOS reports it more than once")
        stage.settle()
        #expect(stage.pointer.primitives.filter(\.isRelease) == [.buttonUp(.primary)])
        #expect(stage.phase == .unavailable && stage.frame == nil)

        let resume = runtime.issueExplicitRecoveryToken()
        runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: resume)
        stage.expectAtRest()
    }

    /// macOS has one release already, but has not confirmed it.
    @Test("The kernel does not say that a button may be down while one of its releases is still on its way")
    func releaseOnItsWay() throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer, freeMode: false), kernel = session.kernel
        pointer.loseThePlannedRelease()
        pointer.once(.posted, of: \.isCleanup) { pause.stop() }
        let request = session.request(.click()), answers = try session.start(request)
        #expect(pause.waitUntilReached())
        kernel.forceFailOpen()
        kernel.waitForTheOutput()
        kernel.drainPointerAcknowledgementsForTests()
        #expect(answers.values.isEmpty)
        pause.resume()
        #expect(try answers.first() == .failed(request, presses: 1))
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }

    // MARK: Only the right button

    /// The mode ends while the release of its click is on its way. When the cleanup runs, that release has arrived, and
    /// the next click holds a button.
    @Test("A cleanup that comes late does not touch the button of the next click",
          arguments: [PointerButton.primary, .secondary])
    func lateCleanup(next button: PointerButton) throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel, pause = PausePoint()
        let startTheCleanup = kernel.holdPointerCleanupForTests()
        stage.pointer.once(.posted, of: \.primitive.isRelease) { kernel.forceFailOpen() }
        let request = session.request(.click())
        #expect(try session.start(request).first() == .failed(request, presses: 1))

        try session.reopen()
        stage.pointer.once(.submitted, of: \.primitive.isPress) { pause.stop() }
        let click = try session.start(session.request(.click(button: button)))
        #expect(pause.waitUntilReached())
        startTheCleanup()
        kernel.drainPointerCleanupForTests()
        #expect(stage.pointer.heldButtons == [button] && stage.pointer.needlessCleanups == 0)
        pause.resume()
        #expect(try click.first().isComplete)
    }

    /// The mode ends while the release of its click is on its way, so the output refuses the one of the cleanup.
    @Test("If a cleanup hears late that its release was refused, the button of the next click still comes up")
    func lateAnswerToACleanup() throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel, answer = PausePoint()
        stage.pointer.beforeCleanupAnswer.once { answer.stop() }
        stage.pointer.once(.posted, of: \.primitive.isRelease) {
            kernel.forceFailOpen()
            #expect(answer.waitUntilReached())
        }
        let request = session.request(.click())
        #expect(try session.start(request).first() == .failed(request, presses: 1))

        try session.reopen()
        stage.pointer.decide { $0.primitive.isRelease && !$0.isCleanup ? .isRefused : .arrives }
        stage.pointer.once(.preparing, of: \.primitive.isRelease) {
            answer.resume()
            kernel.drainPointerCleanupForTests()
        }
        #expect(try session.start(session.request(.click())).first().outcome == .failedAndCleaned)
        #expect(stage.pointer.heldButtons.isEmpty)
    }

    /// The app reads the permission again and again.
    @Test("As long as the permission is there, a click and a drag keep their button", arguments: Act.allCases)
    private func permissionIsStillThere(_ act: Act) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        pointer.once(.submitted, of: \.primitive.isPress) {
            kernel.permissionDidRefresh()
            kernel.drainPointerCleanupForTests()
        }
        #expect(try !act.endsUncertain(in: session))
        #expect(pointer.events == [.init(primitive: .buttonDown(.primary)), .init(primitive: .buttonUp(.primary))])
    }

    // MARK: Before the app quits

    @Test("The app does not quit while a button is down", arguments: [true, false])
    func quit(theReleaseArrives: Bool) throws {
        let click = try StuckClick(refusals: theReleaseArrives ? 6 : .max)
        #expect(try click.kernel.quit().first() == theReleaseArrives)
        #expect(click.pointer.heldButtons.isEmpty == theReleaseArrives)
    }

    @Test("A quit ends a drag, and lets go of its button first")
    func quitDuringADrag() throws {
        let stage = KernelStage()
        _ = try stage.openSession(freeMode: true).pickUp()
        #expect(try stage.kernel.quit().first())
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
        #expect(!stage.kernel.hasOpenMode())
    }

    @Test("A quit waits for a release that is on its way")
    func quitDuringARelease() throws {
        let stage = KernelStage(), session = try stage.openSession(), pause = PausePoint()
        stage.pointer.loseThePlannedRelease()
        stage.pointer.once(.posted, of: \.isCleanup) { pause.stop() }
        _ = try session.start(session.request(.click()))
        #expect(pause.waitUntilReached())
        let isSafe = stage.kernel.quit()
        stage.kernel.waitForTheOutput()
        #expect(isSafe.values.isEmpty)
        pause.resume()
        #expect(try isSafe.first())
    }

    /// While the planned release is on its way, the output takes no other one. So the quit must wait for its end, and
    /// then for the cleanup.
    @Test("If the release of a click gets lost while the app quits, the button comes up first all the same",
          arguments: Act.allCases)
    private func quitDuringALostRelease(_ act: Act) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: act == .drag), pause = PausePoint()
        stage.pointer.decide { $0.primitive.isRelease && !$0.isCleanup ? .isUnconfirmed(arrived: false) : .arrives }
        stage.pointer.once(.posted, of: \.primitive.isRelease) { pause.stop() }
        switch act {
        case .click: _ = try session.start(session.request(.click()))
        case .drag: _ = session.send(session.request(.release(owner: try session.pickUp())))
        }
        #expect(pause.waitUntilReached())
        let isSafe = stage.kernel.quit()
        stage.kernel.drainPointerCleanupForTests()
        #expect(isSafe.values.isEmpty && stage.pointer.heldButtons == [.primary])
        pause.resume()
        #expect(try isSafe.first() && stage.pointer.heldButtons.isEmpty)
    }

    /// An app that hangs can hold up the last look at its control.
    @Test("A last check that still waits holds up no quit and no new start, because macOS has no event yet",
          arguments: Act.allCases)
    private func quitDuringTheLastCheck(_ act: Act) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true), kernel = stage.kernel
        let pause = PausePoint()
        stage.pointer.once(.preparing) { pause.stop() }
        switch act {
        case .click: _ = try session.start(session.request(.click()))
        case .drag: _ = session.send(session.request(.begin(button: .primary)))
        }
        #expect(pause.waitUntilReached())
        kernel.forceFailOpen()
        #expect(kernel.recoverRuntimeHeartbeatAfterExplicitRestart())
        #expect(try kernel.quit().first())
        pause.resume()
    }

    @Test("After Settings has recorded a key, clicks work as before")
    func afterKeyRecording() throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel
        kernel.setPassesEveryKey(true)
        kernel.setPassesEveryKey(false)
        try session.reopen()
        #expect(try session.perform(.click()).isComplete)
    }

    // MARK: What the app knows

    /// Until then, the menu says that a button may still be down.
    @Test("The app hears when no button is down any more, and not before")
    func confirmation() throws {
        let session = try KernelSession(output: FakePointer()), kernel = session.kernel
        let confirmations = Collector<Bool>()
        kernel.setPointerReleaseConfirmationObserver { confirmations.append(kernel.pointerReleaseDebtIsSettled) }
        let owner = try session.pickUp()
        kernel.drainPointerAcknowledgementsForTests()
        #expect(confirmations.values.isEmpty)
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(try confirmations.first())
    }
}

// MARK: - Helpers

/// Something that presses the left button and lets go of it.
private enum Act: CaseIterable, Sendable {
    case click, drag

    /// Does it. True if the runtime then hears that the button may still be down.
    func endsUncertain(in session: KernelSession) throws -> Bool {
        switch self {
        case .click: try session.perform(.click()).outcome == .cleanupUncertain
        case .drag: try session.drag(.release(owner: try session.pickUp())).outcome == .cleanupUncertain
        }
    }
}

/// A click whose button does not come up, so the kernel has stopped for now.
private struct StuckClick {
    let stage = KernelStage()
    let session: KernelSession
    let answers: Collector<PointerEffectAcknowledgement>
    /// How often the kernel has asked macOS for the release.
    let tries: Locked<Int>
    var kernel: SafetyKernel { stage.kernel }
    var pointer: FakePointer { stage.pointer }

    /// The kernel stops after four: the release of the click itself, and three more.
    init(refusals: Int = .max) throws {
        session = try stage.openSession()
        tries = stage.pointer.refuseReleases(refusals)
        answers = try session.start(session.request(.click()))
        #expect(try answers.first().outcome == .cleanupUncertain)
        #expect(tries.value == 4 && pointer.heldButtons == [.primary])
    }
}

/// When the kernel tries again to release a button.
private enum Moment: CaseIterable, Sendable {
    /// The person has given the permission back.
    case permissionIsThere
    /// The person pauses Arpino, or goes on after a pause.
    case pauseOrResume
    /// The person wants to open a mode, or presses Escape.
    case shortcut, tap, escape
    case quit

    func happen(on stage: KernelStage) {
        let kernel = stage.kernel
        switch self {
        case .permissionIsThere: kernel.permissionDidRefresh()
        case .pauseOrResume: kernel.retryRelease()
        case .shortcut:
            #expect(kernel.press("Space", [.shift, .command]).routing == .passThrough)
            kernel.release("Space")
        case .tap: #expect(kernel.openSession(.quick, .window, .testing) == nil)
        case .escape: kernel.tap("Escape")
        case .quit: kernel.prepareForShutdown { _ in }
        }
    }
}

private extension SafetyKernel {
    /// The collector gets whether the app may quit.
    func quit() -> Collector<Bool> {
        let isSafe = Collector<Bool>()
        prepareForShutdown { isSafe.append($0 == .safeToTerminate) }
        return isSafe
    }
}

private extension FakePointer {
    /// macOS refuses this many releases, and then takes them again. Returns how many it was asked for.
    func refuseReleases(_ count: Int) -> Locked<Int> {
        let tries = Locked(0)
        decide { event in
            event.primitive.isRelease && tries.update { $0 += 1; return $0 } <= count ? .isRefused : .arrives
        }
        return tries
    }

    /// macOS refuses the release of a click, but takes the one that the cleanup sends.
    func loseThePlannedRelease() { decide { $0.primitive.isRelease && !$0.isCleanup ? .isRefused : .arrives } }
}
