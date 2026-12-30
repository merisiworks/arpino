import Testing
@testable import ArpinoCore

/// While a key is held in Free Mode, the kernel reads the keyboard again and again, even if nothing moves. These tests
/// say when it reads and what follows if it cannot.
@Suite("The checks of the held keys")
struct HeldKeyCheckTests {
    // MARK: When the keys are read

    @Test("The keys are read every 50 milliseconds, as long as one is held")
    func interval() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        #expect(stage.timers.heldKeys.delays.isEmpty)
        stage.press("Space")
        for _ in 1...3 {
            #expect(stage.nextCheck == .milliseconds(50))
            stage.advance(by: .milliseconds(50))
        }
        stage.release("Space")
        stage.advance(by: .milliseconds(50))
        #expect(stage.timers.heldKeys.delays.isEmpty)
    }

    @Test("If a step finds a button key up, the next check comes when the time for its release is over")
    func earlierCheck() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        stage.hideRelease(of: "Space")
        stage.advance(by: .milliseconds(10))
        #expect(stage.nextCheck == .milliseconds(30))
    }

    @Test("If it takes a while to set the timer, the check still comes at its moment", arguments: [(20, 30), (60, 0)])
    func slowTimer(milliseconds: Int, left: Int) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.onceACheckIsSet { stage.clock.update { $0 += Duration.milliseconds(milliseconds).nanoseconds } }
        stage.press("Space")
        #expect(stage.nextCheck == .milliseconds(left))
    }

    @Test("Until an earlier check is set, the later one stays and can do the work of both", arguments: [false, true])
    func replacement(laterOneFires: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        stage.hideRelease(of: "Space")
        // The step after 10 milliseconds finds the key up, so a check is needed 30 milliseconds later.
        stage.onceACheckIsSet {
            #expect(stage.nextCheck == .milliseconds(40), "the check from before")
            guard laterOneFires else { return }
            stage.clock.update { $0 += Duration.milliseconds(40).nanoseconds }
            stage.timers.heldKeys.fireNext()
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.nextCheck == (laterOneFires ? nil : .milliseconds(30)))
        #expect(stage.frame?.content == (laterOneFires ? nil : .freeMode))
    }

    // MARK: What a read says

    @Test("A step that waits is not made if any other check finds its button key up")
    func otherCheck() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.press("D")
        let readOfD = stage.duringRead(of: "D")
        stage.pointer.once(.preparing) {
            // The last check of the step has read Space and now reads D. Meanwhile Space goes up, and the timer of the
            // held keys fires.
            readOfD.once {
                stage.hideRelease(of: "Space")
                stage.timers.heldKeys.fireNext()
            }
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.isEmpty && stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(30))
        stage.expectAtRest()
    }

    /// The keyboard itself never shows such a key, so every read says that it is up.
    @Test("A key that another program sends works until its own release")
    func keyOfAnotherProgram() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for key in ["Space", "D"] {
            stage.send(KeyEvent(physicalKey: key, phase: .down, canBeRead: false))
            stage.advance(by: .milliseconds(100))
            #expect(stage.pointer.heldButtons == [.primary])
        }
        #expect(stage.pointer.events.count > 5, "the button goes down, and the pointer moves")
        stage.send(.up("D"))
        stage.send(.up("Space"))
        #expect(stage.pointer.heldButtons.isEmpty && stage.frame?.content == .freeMode)
        let events = stage.pointer.events
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events == events)
    }

    /// That program can end before it sends the release, and no read can find that out.
    @Test("A key that another program holds counts until no key of Free Mode has come for ten seconds")
    func silentKeyOfAnotherProgram() {
        let stage = RuntimeStage(.steady.with(\.freeMode.autoOffSeconds, nil))
        stage.openFreeMode()
        stage.send(KeyEvent(physicalKey: "Comma", phase: .down, canBeRead: false))
        for _ in 1...3 {
            // The person is there and uses Free Mode.
            stage.advance(by: .milliseconds(9_900))
            stage.tap("J")
        }
        let atTheLastKey = stage.pointer.events.count
        stage.advance(by: .milliseconds(9_900))
        let shortlyBefore = stage.pointer.events.count
        #expect(shortlyBefore > atTheLastKey)
        stage.advance(by: .milliseconds(200))
        let events = stage.pointer.events
        #expect(events.count > shortlyBefore)
        stage.advance(by: .seconds(5))
        #expect(stage.pointer.events == events && stage.frame?.content == .freeMode)
        // Its release comes after all and means nothing. The next press counts again.
        #expect(stage.send(.up("Comma")) == .consume && stage.pointer.events == events)
        stage.press("Comma")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events.count > events.count)
    }

    /// The person can be typing into the app in front and not know that the key still counts.
    @Test("For that, a key that means nothing in Free Mode is no sign of the person")
    func otherKey() throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true), kernel = stage.kernel
        kernel.setKeyStateProbe { _ in false }
        _ = kernel.observeInput(KeyEvent(physicalKey: "Comma", phase: .down, canBeRead: false))
        for second in 1...10 {
            #expect(kernel.heldContributions(for: session.token)?.scrollDirections == [.down])
            stage.letPass(.seconds(1))
            #expect(kernel.observeInput(.down("1")).routing == .passThrough)
            _ = kernel.observeInput(.up("1"))
            _ = kernel.letPass(.down("2"))
            _ = kernel.observeInput(.up("2"))
            // The second check comes soon after the first one and proves what that has found.
            for _ in 1...2 {
                #expect(kernel.confirmHeldInput(for: session.token) == .confirmed, "\(second)")
                stage.letPass(.milliseconds(1))
            }
        }
        #expect(kernel.heldContributions(for: session.token)?.scrollDirections.isEmpty == true)
    }

    /// While the drag key holds the item, Arpino keeps every key, also those that mean nothing.
    @Test("If such a key holds the button, the button comes up then, and Free Mode closes, whatever else is typed",
          arguments: ["Space", "U"], [false, true])
    func silentButtonOfAnotherProgram(key: String, personTypes: Bool) {
        let stage = RuntimeStage(.steadyHold.with(\.freeMode.autoOffSeconds, nil))
        stage.openFreeMode()
        stage.send(KeyEvent(physicalKey: key, phase: .down, canBeRead: false))
        for _ in 1...9 {
            stage.advance(by: .seconds(1))
            if personTypes { stage.tap("I") }
        }
        stage.advance(by: .milliseconds(900))
        #expect(stage.pointer.heldButtons == [.primary])
        stage.advance(by: .milliseconds(200))
        #expect(stage.pointer.heldButtons.isEmpty && stage.pointer.primitives.last == .buttonUp(.primary))
        stage.expectAtRest()
    }

    /// macOS sends the press of a held key again and again, also when nobody is there.
    @Test("For that, the repeats of the key itself count, but not those of another key",
          arguments: [("U", true), ("P", false)])
    func repeats(key: String, holds: Bool) {
        let stage = RuntimeStage(.steadyHold.with(\.freeMode.autoOffSeconds, nil))
        stage.openFreeMode()
        stage.send(KeyEvent(physicalKey: "U", phase: .down, canBeRead: false))
        if key != "U" { stage.send(KeyEvent(physicalKey: key, phase: .down, canBeRead: false)) }
        for second in 1...30 {
            stage.advance(by: .seconds(1))
            stage.send(KeyEvent(physicalKey: key, phase: .down, isRepeat: true, canBeRead: false))
            #expect(stage.pointer.heldButtons == (holds || second <= 10 ? [.primary] : []))
        }
    }

    @Test("If a key event comes during a read, the keys are read again")
    func keyEventDuringRead() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.duringRead(of: "D").once { stage.meanwhile(.down("Z")) }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.count == 1)
    }

    @Test("If key events come during every read, nothing moves, and the third such check in a row closes Free Mode")
    func unreadableKeys() {
        let stage = RuntimeStage(.steady), isTyping = Locked(true)
        stage.openFreeMode()
        stage.press("D")
        stage.kernel.setKeyStateProbe { _ in
            if isTyping.value { stage.meanwhile(.down("Z")) }
            return true
        }
        // The checks come after 50 and 60 milliseconds, and the third one can read the keys.
        stage.advance(by: .milliseconds(65))
        #expect(stage.pointer.requests.isEmpty)
        isTyping.value = false
        stage.advance(by: .milliseconds(5))
        #expect(stage.pointer.requests.count == 1)

        // The next ones come after 120, 130 and 140 milliseconds.
        isTyping.value = true
        stage.advance(by: .milliseconds(69))
        #expect(stage.pointer.requests.count == 1 && stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        #expect(stage.frame == nil)
        stage.expectAtRest()
    }
}

private extension RuntimeStage {
    /// The time until the next check. Nil if none is set.
    var nextCheck: Duration? { timers.heldKeys.timeLeft.first?.map { .nanoseconds($0) } }

    /// The next check is chosen, and its timer is not set yet. The action runs there once.
    func onceACheckIsSet(_ action: @escaping @Sendable () -> Void) {
        let hook = Hook()
        hook.once(action)
        runtime.lock.withLock { runtime.testHooks.willArmHeldKeyCheck = { hook.pass() } }
    }
}
