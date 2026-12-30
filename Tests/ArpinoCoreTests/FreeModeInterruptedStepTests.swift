import Testing
@testable import ArpinoCore

/// In these tests something happens while a step is on its way. `FreeModeStepMoment` has the moments of a step.
@Suite("In the middle of a step of Free Mode")
struct FreeModeInterruptedStepTests {
    // MARK: A key

    @Test("A step is not made if its key goes up before the last check, but the lines of a press always come",
          arguments: FreeModeStepKind.allCases, FreeModeStepMoment.allCases)
    func release(step: FreeModeStepKind, moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: moment) { stage.meanwhile(.up(step.key)) }
        stage.advance(by: .seconds(1))
        #expect(stage.count(of: step) == (step == .lines || moment.isAfterLastCheck ? 1 : 0))
        stage.expectFreeModeGoesOn()
    }

    @Test("The last check of a step also finds a key whose release macOS hides",
          arguments: [FreeModeStepKind.move, .pixels], FreeModeStepMoment.allCases)
    func hiddenRelease(step: FreeModeStepKind, moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: moment) { stage.hideRelease(of: step.key) }
        stage.advance(by: .seconds(1))
        #expect(stage.count(of: step) == (moment.isAfterLastCheck ? 1 : 0))
        stage.expectFreeModeGoesOn()
    }

    @Test("If the timer of the held keys finds the key up first, that also stops the step",
          arguments: [FreeModeStepKind.move, .pixels], FreeModeStepMoment.allCases)
    func releaseFoundByTimer(step: FreeModeStepKind, moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: moment) {
            stage.hideRelease(of: step.key)
            stage.timers.heldKeys.fireNext()
        }
        stage.advance(by: .seconds(1))
        #expect(stage.count(of: step) == (moment.isAfterLastCheck ? 1 : 0))
        stage.expectFreeModeGoesOn()
    }

    @Test("A tap of a key that has nothing to do with the step does not stop it", arguments: [
        (.move, "Comma"), (.move, "Space"), (.pixels, "D"), (.lines, "D"), (.lines, "K"),
    ] as [(FreeModeStepKind, String)])
    func otherKey(step: FreeModeStepKind, key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: .waiting) {
            stage.meanwhile(.down(key))
            stage.meanwhile(.up(key))
        }
        #expect(stage.count(of: step) == 1)
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("A new speed or direction takes back the step that waits, and only the next one follows it", arguments: [
        (.move, "K", [.move(to: DesktopPoint(x: 112, y: 100))]),
        (.move, "S", [.move(to: DesktopPoint(x: 104, y: 104))]),
        (.move, "A", []),
        (.pixels, "K", [.lineScroll(.down), .scroll(.down(12))]),
        (.pixels, "Slash", [
            .lineScroll(.down), .lineScroll(.right), .scroll(PointerPixelScrollDelta(horizontal: -4, vertical: -4)),
        ]),
        (.pixels, "M", [.lineScroll(.down), .lineScroll(.up)]),
    ] as [(FreeModeStepKind, String, [PointerEffectPrimitive])])
    func newSpeedOrDirection(step: FreeModeStepKind, key: String, events: [PointerEffectPrimitive]) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: .waiting) { stage.meanwhile(.down(key)) }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == events)
    }

    @Test("Of the keys during a step, only those that are still held afterwards count", arguments: [
        FreeModeStepMoment.checked, .arrived,
    ])
    func keysDuringStep(moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: moment) {
            for event in [KeyEvent.down("K"), .up("K"), .up("D"), .down("W")] { stage.meanwhile(event) }
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100), DesktopPoint(x: 106, y: 94)])
    }

    // MARK: A scroll key

    @Test("Scroll keys that go down during a step scroll their lines after it, in order",
          arguments: FreeModeStepMoment.allCases)
    func scrollKeysDuringStep(moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: moment) {
            stage.expectNoRequest {
                stage.meanwhile(.down("Comma"))
                stage.meanwhile(.down("Slash"))
            }
        }
        #expect(stage.pointer.lineScrolls == [.down, .right])
    }

    @Test("Presses that come while the lines of another one are on their way scroll theirs afterwards", arguments: [
        ([.up("Comma"), .down("Comma")], [.down, .down]),
        ([.up("Comma"), .down("Comma"), .up("Comma")], [.down, .down]),
        ([.down("Slash"), .up("Comma")], [.down, .right]),
        ([.down("Slash"), .up("Slash")], [.down, .right]),
    ] as [([KeyEvent], [PointerLineScrollDelta])])
    func linesDuringLines(events: [KeyEvent], lines: [PointerLineScrollDelta]) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.lines, at: .waiting) {
            for event in events { stage.meanwhile(event) }
        }
        #expect(stage.pointer.lineScrolls == lines)
    }

    // MARK: A button key

    @Test("A button key beside a key that scrolls closes Free Mode, and the step that waits is not made", arguments: [
        FreeModeStepKind.lines, .pixels,
    ])
    func buttonKeyBesideScrollKey(step: FreeModeStepKind) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: .waiting) { stage.meanwhile(.down("Space")) }
        #expect(stage.count(of: step) == 0 && stage.pointer.lineScrolls.count == stage.pointer.events.count)
        stage.expectAtRest()
    }

    @Test("A button key takes back lines that wait, and the next press of their key scrolls again", arguments: [
        FreeModeStepMoment.waiting, .checked,
    ])
    func buttonKeyWhileLinesWait(moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.lines, at: moment) {
            // Two opposite scroll keys scroll nowhere, so the button key closes nothing.
            stage.meanwhile(.down("M"))
            stage.meanwhile(.down("Space"))
        }
        stage.release("Space")
        stage.release("Comma")
        stage.press("Comma")
        let first: [PointerEffectPrimitive] = moment == .checked ? [.lineScroll(.down)] : []
        #expect(stage.pointer.primitives
            == first + [.buttonDown(.primary), .buttonUp(.primary), .lineScroll(.down)])
        #expect(stage.frame?.content == .freeMode)
    }

    @Test("Lines that wait are taken back by a button key")
    func buttonKeyBeforeTheLines() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        // The lines of the second press wait until the overlay shows the first one.
        stage.screen.holdAnswers()
        stage.press("Comma")
        stage.press("M")
        stage.press("Space")
        stage.showFrames()
        #expect(stage.pointer.primitives == [.lineScroll(.down), .buttonDown(.primary)])
    }

    @Test("A tap of a button key clicks as soon as a step that was taken back has ended")
    func clickAfterStep() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.pixels, at: .waiting) {
            for event in [KeyEvent.up("Comma"), .down("Space"), .up("Space")] { stage.meanwhile(event) }
        }
        #expect(stage.pointer.primitives == [.lineScroll(.down), .buttonDown(.primary), .buttonUp(.primary)])
        #expect(stage.frame?.content == .freeMode)
    }

    // MARK: The end of Free Mode

    @Test("Whatever closes Free Mode also stops the step that waits, and no timer is needed for that",
          arguments: FreeModeStepKind.allCases, Ending.allCases)
    func endingWhileStepWaits(step: FreeModeStepKind, ending: Ending) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: .waiting) { ending.happens(on: stage) }
        #expect(stage.frame == nil)
        stage.advance(by: .seconds(1))
        #expect(stage.count(of: step) == 0 && stage.timers.pending.isEmpty)
    }

    @Test("No step follows if Free Mode closes while macOS is asked where the pointer is", arguments: Ending.allCases)
    func endingDuringPointerRead(ending: Ending) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: .pointerRead) { ending.happens(on: stage) }
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.events.isEmpty)
        #expect(stage.frame == nil && stage.timers.pending.isEmpty)
    }

    @Test("If Free Mode closes after the last check, the step still arrives. It is the last one",
          arguments: Ending.allCases, [FreeModeStepMoment.checked, .arrived])
    func endingAfterLastCheck(ending: Ending, moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: moment) { ending.happens(on: stage) }
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100)])
        #expect(stage.frame == nil && stage.timers.pending.isEmpty)
    }

    @Test("If Free Mode closes before the overlay shows a key, that key moves and scrolls nothing",
          arguments: Ending.allCases)
    func endingBeforeFrame(ending: Ending) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.screen.holdAnswers()
        stage.press("D")
        stage.press("Comma")
        ending.happens(on: stage)
        // The overlay says too late that it shows them.
        stage.screen.answerAll()
        stage.settle()
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.events.isEmpty)
        #expect(stage.frame == nil && stage.timers.pending.isEmpty)
    }

    @Test("Escape hides the overlay at once, although a step is still on its way",
          arguments: FreeModeStepMoment.allCases)
    func escapeHidesAtOnce(moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: moment) {
            stage.meanwhile(.down("Escape"))
            #expect(stage.frame == nil && stage.phase == .ready)
        }
    }

    @Test("If the main thread hangs, the next step closes Free Mode, and the menu says why")
    func hangBeforeStep() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.clock.update { $0 += Duration.seconds(1).nanoseconds }
        stage.timers.steps.fireNext()
        stage.settle()
        #expect(stage.pointer.requests.isEmpty && stage.frame == nil)
        #expect(stage.status == .unavailable(.runtimeHeartbeatStalled))
    }

    @Test("If macOS refuses a step, or does not confirm it, Free Mode closes", arguments: FreeModeStepKind.allCases, [
        .isRefused, .isUnconfirmed(arrived: true), .isUnconfirmed(arrived: false),
    ] as [FakePointer.Outcome])
    func refusedStep(step: FreeModeStepKind, outcome: FakePointer.Outcome) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.pointer.decide { step.fits($0) ? outcome : .arrives }
        stage.make(step)
        stage.expectAtRest()
    }
}

extension FreeModeInterruptedStepTests {
    /// What can close Free Mode at any moment.
    enum Ending: CaseIterable, Sendable {
        case escape, mouseClick, password, limit, hang
        case pause, newSettings, otherDisplays, keyRecording, quit
        case lostPermission, lockedScreen, brokenKeyStream

        func happens(on stage: RuntimeStage) {
            let runtime = stage.runtime
            switch self {
            case .escape: stage.meanwhile(.down("Escape"))
            case .mouseClick: runtime.mouseButtonPressed()
            case .password: stage.secureTypingIsOn.value = true
            case .limit: stage.advanceWithoutTimers(by: .seconds(10))
            case .hang:
                stage.mainThreadHangs.value = true
                stage.clock.update { $0 += Duration.seconds(1).nanoseconds }
            case .pause: runtime.setPaused(true)
            case .newSettings: runtime.replaceEnvironment(stage.environment.with(\.configurationGeneration, 8))
            case .otherDisplays: runtime.replaceEnvironment(stage.environment.with(\.displaySnapshot, .twoDisplays))
            case .keyRecording: runtime.setKeyRecording(true)
            case .quit: runtime.prepareForTermination { _ in }
            case .lostPermission: stage.hasPermission.value = false
            case .lockedScreen: runtime.handleSafetyFailure(.systemSessionUnavailable)
            case .brokenKeyStream: runtime.inputStreamDisconnected()
            }
        }
    }
}

private extension RuntimeStage {
    /// The overlay shows no held key, and the next key moves the pointer.
    func expectFreeModeGoesOn(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(frame?.freeMode?.keys == FreeModeHeldKeys(), sourceLocation: sourceLocation)
        let before = pointer.location
        press("S")
        advance(by: .milliseconds(10))
        release("S")
        #expect(before.map { DesktopPoint(x: $0.x, y: $0.y + 6) } == pointer.location, sourceLocation: sourceLocation)
    }
}
