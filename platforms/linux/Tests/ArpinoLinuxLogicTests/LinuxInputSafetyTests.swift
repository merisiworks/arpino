import ArpinoLinuxLogic
import ArpinoWindowsLogic
import MerisiCore
import Testing

@Suite("Linux keyboard custody")
struct LinuxInputSafetyTests {
    static let rightControlTap = ActivationGestureBindings(
        display: ModifierActivationGesture(modifier: .rightControl, tap: .singleTap))

    @Test func idleTypingNeverPassesThroughArpino() {
        let rig = Rig()
        rig.tap(Key.a)
        rig.down(Key.leftShift); rig.tap(Key.s); rig.up(Key.leftShift)
        #expect(rig.kernel.grabCount == 0)
        #expect(rig.kernel.desktop.down[SimulatedDesktop.arpinoKeyboard] == nil)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up", "42 down", "31 down", "31 up", "42 up"])
    }

    @Test func rightControlTapOpensAndTakesTheKeyboardBeforeTheNextKey() {
        let rig = Rig(bindings: Self.rightControlTap)
        rig.runtime.onGesture = { rig.sessionActive = true }
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
        #expect(rig.kernel.grabbed == [Rig.board])
        let before = rig.kernel.desktop.log
        #expect(before == ["97 down", "97 up"])
        rig.tap(Key.a)
        #expect(rig.kernel.desktop.log == before)
        #expect(rig.runtime.keys == ["A down", "A up"])
    }

    @Test func sessionEndingOnAReleaseGivesTheKeyboardBackAtOnce() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.a)
        rig.sessionActive = false       // Core ends the session on this release
        rig.up(Key.a)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.log.isEmpty)
        #expect(rig.kernel.desktop.orphanReleases == 0)
        rig.tap(Key.s)
        #expect(rig.kernel.desktop.log == ["31 down", "31 up"])
    }

    @Test func sessionEndingOnAPressWaitsForThatKeyToComeUp() {
        let rig = Rig()
        rig.setSession(true)
        rig.kernel.key(Key.esc, 1, on: Rig.board)
        rig.runtime.consumes = { _ in rig.sessionActive = false; return true }
        rig.read()
        #expect(rig.kernel.grabbed == [Rig.board])
        #expect(rig.kernel.desktop.log.isEmpty)
        rig.up(Key.esc)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.orphanReleases == 0)
    }

    @Test func aNewKeyboardEndsCustodyEvenWhileTheLastKeyIsStillHeld() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.a)
        rig.sessionActive = false
        rig.read()
        #expect(rig.kernel.grabbed == [Rig.board])
        rig.kernel.plug(Rig.second)
        rig.read()
        #expect(rig.outcome == .failed(code: LinuxInputEngine.keyboardAppeared))
        #expect(rig.kernel.grabbed.isEmpty)
    }

    @Test func aHeldKeyKeepsTheGridClosed() {
        let rig = Rig()
        rig.down(Key.leftShift)
        rig.setSession(true)
        #expect(!rig.sessionActive)
        rig.up(Key.leftShift)
        // Nothing waits for the key to come up.
        #expect(rig.kernel.grabCount == 0)
        #expect(rig.kernel.desktop.isNothingDown)
        rig.setSession(true)
        #expect(rig.sessionActive && rig.kernel.grabbed == [Rig.board])
    }

    @Test func aKeyDownWhenTheKeyboardWasOpenedKeepsTheGridClosed() {
        let rig = Rig(held: [Key.a])
        rig.setSession(true)
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        rig.up(Key.a)
        rig.setSession(true)
        #expect(rig.kernel.grabbed == [Rig.board])
    }

    @Test func aPressWaitingUnreadKeepsTheGridClosed() {
        let rig = Rig()
        rig.kernel.key(Key.a, 1, on: Rig.board)   // reached the desktop, not yet read
        rig.setSession(true)
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        rig.read()
        rig.up(Key.a)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.grabCount == 0)
    }

    @Test func pressSlippingInDuringTheTakeMakesItStepBack() {
        let rig = Rig()
        rig.kernel.duringGrab = { rig.kernel.key(Key.a, 1, on: Rig.board) }
        rig.setSession(true)
        #expect(!rig.sessionActive)
        #expect(rig.kernel.grabCount == 1 && rig.kernel.grabbed.isEmpty)
        rig.read()
        rig.up(Key.a)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.grabbed.isEmpty && rig.outcome == .running)
    }

    /// The grab is already effective. Only Arpino saw this press. Giving
    /// back the keyboard here would deliver a lone release to the desktop.
    @Test func firstKeyAfterAGrabKeepsItsReleaseOnTheSameDevice() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.runtime.consumes = { _ in false }
        rig.kernel.afterGrab = { rig.kernel.key(Key.a, 1, on: Rig.board) }
        rig.setSession(true)
        #expect(rig.sessionActive && rig.kernel.grabbed == [Rig.board, Rig.second])
        rig.read()
        rig.down(Key.a, on: Rig.second)
        rig.up(Key.a, on: Rig.board)
        rig.up(Key.a, on: Rig.second)
        rig.setSession(false)
        #expect(rig.kernel.grabbed.isEmpty && rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.kernel.emitted == [LinuxKeyEmission(Key.a, isDown: true), LinuxKeyEmission(Key.a, isDown: false)])
    }

    @Test func heldStateWithoutAnOwnedPressStillDropsTheTap() {
        let rig = Rig()
        rig.kernel.afterGrab = {
            rig.kernel.handsOver = false
            rig.kernel.key(Key.a, 1, on: Rig.board)
        }
        rig.setSession(true)
        #expect(!rig.sessionActive && rig.kernel.grabbed.isEmpty)
        rig.kernel.handsOver = true
        rig.read()
        rig.up(Key.a)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.kernel.emitted.isEmpty)
    }

    /// Also when it came up again: Arpino cannot say whose it was.
    @Test func aWholeTapSlippingInDuringTheTakeMakesItStepBack() {
        let rig = Rig()
        rig.kernel.duringGrab = { rig.kernel.key(Key.a, 1, on: Rig.board); rig.kernel.key(Key.a, 0, on: Rig.board) }
        rig.setSession(true)
        rig.read()
        #expect(!rig.sessionActive && rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.kernel.emitted.isEmpty)
    }

    @Test func wholeTapReadLateIsNotSentTwice() {
        let rig = Rig()
        rig.kernel.key(Key.a, 1, on: Rig.board)
        rig.kernel.key(Key.a, 0, on: Rig.board)
        rig.setSession(true)
        rig.runtime.consumes = { _ in false }
        rig.read()
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
    }

    @Test func wholeTapReadAfterGivingBackIsNotLost() {
        let rig = Rig()
        rig.setSession(true)
        rig.kernel.key(Key.a, 1, on: Rig.board)
        rig.kernel.key(Key.a, 0, on: Rig.board)
        rig.setSession(false)
        rig.read()
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.kernel.desktop.isNothingDown)
    }

    @Test func modifiersPassWhileTheKeyboardIsHeldAndComeUpOnce() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        #expect(rig.kernel.desktop.down[SimulatedDesktop.arpinoKeyboard] == [Key.leftShift])
        rig.tap(Key.a)
        rig.setSession(false)
        // Shift is still down, so the keyboard stays until it is released.
        #expect(rig.kernel.grabbed == [Rig.board])
        rig.up(Key.leftShift)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.desktop.log == ["42 down", "42 up"])
        #expect(rig.kernel.grabbed.isEmpty)
    }

    @Test func autoRepeatIsNeverResent() {
        let rig = Rig()
        rig.setSession(true)
        rig.runtime.consumes = { _ in false }
        rig.down(Key.a)
        for _ in 0..<5 { rig.kernel.key(Key.a, 2, on: Rig.board) }
        rig.read()
        rig.up(Key.a)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.runtime.keys.filter { $0 == "A repeat" }.count == 5)
    }

    @Test func sameKeyResentFromTwoKeyboardsComesUpWithTheLast() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.setSession(true)
        #expect(rig.kernel.grabbed == [Rig.board, Rig.second])
        rig.down(Key.leftShift)
        rig.down(Key.leftShift, on: Rig.second)
        rig.up(Key.leftShift)
        #expect(rig.kernel.desktop.down[SimulatedDesktop.arpinoKeyboard] == [Key.leftShift])
        rig.up(Key.leftShift, on: Rig.second)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.desktop.log == ["42 down", "42 up"])
    }

    /// All keyboards or none: a key that is down on another one, which only
    /// the desktop knows of, never meets the same key in a session.
    @Test func aKeyDownOnAnyKeyboardKeepsTheGridClosed() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.down(Key.leftShift, on: Rig.second)
        rig.setSession(true)
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        rig.up(Key.leftShift, on: Rig.second)
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        rig.setSession(true)
        #expect(rig.kernel.grabbed == [Rig.board, Rig.second])
    }

    /// A key that is still down from the last session is no better.
    @Test func aKeyHeldSinceTheLastSessionKeepsTheGridClosed() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.setSession(true)
        rig.down(Key.leftShift, on: Rig.second)
        rig.setSession(false)
        #expect(rig.kernel.grabbed == [Rig.second])
        rig.setSession(true)
        #expect(!rig.sessionActive && rig.kernel.grabbed == [Rig.second])
        rig.up(Key.leftShift, on: Rig.second)
        #expect(rig.kernel.grabbed.isEmpty && rig.kernel.desktop.isNothingDown)
    }

    @Test func forceReleaseLetsEverythingGoAndStaysReleased() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        rig.down(Key.a)
        rig.custody.forceRelease()
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.isNothingDown)
        rig.up(Key.a); rig.up(Key.leftShift)
        rig.tap(Key.s)
        _ = rig.engine.reconcile()
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.desktop.down[SimulatedDesktop.arpinoKeyboard]?.isEmpty != false)
        rig.custody.forceRelease()
        #expect(rig.kernel.ungrabCount == 1)
    }

    @Test func keyboardIsNotGivenBackWhileAPressWaitsUnread() {
        let rig = Rig()
        rig.setSession(true)
        rig.kernel.key(Key.a, 1, on: Rig.board)
        rig.setSession(false)
        #expect(rig.kernel.grabbed == [Rig.board])
        rig.read()
        rig.up(Key.a)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.orphanReleases == 0)
        #expect(rig.kernel.desktop.isNothingDown)
    }

    @Test func keyboardIsNotTakenBeforeAReleaseHasBeenRead() {
        let rig = Rig()
        rig.down(Key.a)
        rig.kernel.key(Key.a, 0, on: Rig.board)
        rig.setSession(true)
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        rig.read()
        #expect(rig.kernel.grabCount == 0)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
    }

    @Test func sameKeyResentFromTwoKeyboardsIsSentOnce() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.setSession(true)
        rig.runtime.consumes = { _ in false }
        rig.down(Key.a); rig.down(Key.a, on: Rig.second)
        rig.up(Key.a); rig.up(Key.a, on: Rig.second)
        #expect(rig.kernel.emitted == [LinuxKeyEmission(Key.a, isDown: true), LinuxKeyEmission(Key.a, isDown: false)])
    }

    @Test func nothingIsTakenOrSentAfterAnEmergency() {
        let rig = Rig()
        rig.setSession(true)
        rig.kernel.key(Key.a, 1, on: Rig.board)
        rig.custody.forceRelease()
        // The hung thread comes back with the key it had already read.
        rig.custody.pressed(Key.a, on: Rig.board, consumed: false)
        rig.kernel.key(Key.a, 0, on: Rig.board)
        rig.custody.released(Key.a, on: Rig.board)
        #expect(rig.kernel.emitted.isEmpty)
        #expect(rig.custody.take() == .notNow)
        #expect(rig.kernel.grabCount == 1)
        #expect(rig.kernel.grabbed.isEmpty)
    }

    /// What was read in the same round as a loss, on any keyboard, is not
    /// acted on: something before it may be what was lost.
    @Test func nothingReadBeforeALossIsDecidedOn() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.setSession(true)
        rig.kernel.key(Key.a, 1, on: Rig.board)
        rig.kernel.key(Key.a, 0, on: Rig.board)
        rig.kernel.loseEvents(of: Rig.second)
        rig.read()
        #expect(rig.outcome == .failed(code: LinuxInputEngine.eventsLost))
        #expect(rig.runtime.keys.isEmpty)
        #expect(rig.kernel.emitted.isEmpty)
        #expect(rig.rounds.queue.isEmpty)
    }

    /// Arpino writes to a real keyboard only for a key that is stuck for
    /// certain. One pressed after it asked what is down is simply being typed.
    @Test func aKeyPressedAfterTheQuestionIsNotCalledStuck() {
        nonisolated(unsafe) var time: UInt64 = 100, waiting: [LinuxKeyEvent] = []
        nonisolated(unsafe) var isPressed = false
        func pressOnce() {
            guard !isPressed else { return }
            isPressed = true
            time += 1
            waiting.append(LinuxKeyEvent(device: Rig.board, code: Key.s, value: 1, timeNanoseconds: time))
        }
        var view = LinuxDesktopView(
            read: { defer { waiting = [] }; return LinuxKeyRead(events: waiting) },
            // Nothing is down yet; the press follows this answer.
            held: { pressOnce(); return [] }, now: { time += 1; return time }, pause: {})
        nonisolated(unsafe) var completed: [UInt16] = []
        #expect(view.settle { completed.append($0); return true } && completed == [])
        // The same press, still down for the desktop but up by a later answer.
        #expect(!view.settle { completed.append($0); return false })
        // Written, but the desktop did not get it.
        #expect(!view.settle { completed.append($0); return true })
        #expect(view.settle {
            completed.append($0)
            waiting.append(LinuxKeyEvent(device: Rig.board, code: $0, value: 0, timeNanoseconds: time))
            return true
        })
        #expect(completed == [Key.s, Key.s, Key.s])
    }

    /// Not even for a moment: the caller may take its time.
    @Test func aFailedTakeKeepsNone() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.kernel.busy = [Rig.second]
        #expect(rig.custody.take() == .impossible(code: LinuxKeyCustody.notOwned))
        #expect(rig.kernel.grabCount == 1)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(!rig.custody.hasGrab)
    }

    /// A letter typed right after the tap may come while Arpino asks whether
    /// every key is up. It belongs to the desktop, and the grid stays closed.
    @Test func aLetterDuringTheQuestionKeepsTheGridClosed() {
        let rig = Rig()
        rig.kernel.duringRestCheck = { rig.kernel.key(Key.a, 1, on: Rig.board) }
        rig.setSession(true)
        rig.read()
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        rig.up(Key.a)
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
    }

    @Test func unpluggingReleasesWhatItHeld() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        rig.down(Key.a)
        rig.kernel.unplug(Rig.board)
        rig.read()
        #expect(rig.outcome == .failed(code: LinuxInputEngine.keyboardGone))
        #expect(rig.kernel.desktop.isNothingDown)
        // Core is not told of a release nobody saw. Its session is over.
        #expect(rig.runtime.keys == ["A down"])
        #expect(rig.runtime.disconnects == 1)
        #expect(!rig.gate.isOpen)
    }

    @Test(arguments: [[], [Key.leftShift]] as [Set<UInt16>], [true, false])
    func aKeyboardPluggedInDuringASessionEndsIt(held: Set<UInt16>, canBeRead: Bool) {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        let isEnded = rig.runtime.onDisconnect
        rig.runtime.onDisconnect = { #expect(!rig.gate.isOpen); isEnded() }    // output first
        if !canBeRead { rig.kernel.unopenable = [Rig.second] }
        rig.kernel.plug(Rig.second, held: held)
        rig.read()
        #expect(!rig.sessionActive && rig.outcome != .running)
        #expect(rig.kernel.grabbed.isEmpty && rig.kernel.desktop.isNothingDown)
    }

    /// One that cannot be read keeps the grid closed, until it can be.
    @Test func aKeyboardThatCannotBeReadKeepsTheGridClosed() {
        let rig = Rig(bindings: Self.rightControlTap)
        rig.runtime.onGesture = { rig.sessionActive = true }
        rig.kernel.unopenable = [Rig.second]
        rig.kernel.plug(Rig.second)
        rig.read()
        #expect(rig.outcome == .running && rig.notes == [.deviceUnreadable])
        rig.tap(Key.rightCtrl)
        #expect(!rig.sessionActive && rig.kernel.grabCount == 0)
        rig.kernel.unopenable = []
        rig.read()
        #expect(rig.notes.isEmpty)
        rig.tap(Key.rightCtrl)
        #expect(rig.sessionActive && rig.kernel.grabbed == [Rig.board, Rig.second])
    }

    @Test func mouseButtonOnAKeyboardNodeGivesItUpForGood() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.mouseLeft)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.outcome == .failed(code: LinuxInputEngine.keyboardIsAMouse))
        rig.up(Key.mouseLeft)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.isNothingDown)
        // The next run knows.
        let next = Rig(devices: [])
        next.attach(Rig.board, isExcluded: true)
        next.attach(Rig.second)
        next.setSession(true)
        #expect(next.kernel.grabbed == [Rig.second])
    }

    @Test func eventsLostDuringASessionEndIt() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        rig.down(Key.a)
        rig.kernel.key(Key.leftShift, 0, on: Rig.board)
        rig.kernel.key(Key.a, 0, on: Rig.board)
        rig.dropEvents()
        #expect(rig.outcome == .failed(code: LinuxInputEngine.eventsLost))
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.runtime.keys == ["A down"])
        #expect(rig.runtime.disconnects == 1)
        #expect(!rig.gate.isOpen)
    }

    /// Loss ends the run, session or not: nothing read before it counts.
    @Test func eventsLostWhileIdleEndTheRunToo() {
        let rig = Rig(bindings: Self.rightControlTap)
        rig.down(Key.rightCtrl)
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        rig.kernel.key(Key.leftShift, 1, on: Rig.board)
        rig.dropEvents()
        #expect(rig.outcome == .failed(code: LinuxInputEngine.eventsLost))
        #expect(rig.runtime.gestures.isEmpty)       // a lost release is no tap
        #expect(!rig.gate.isOpen)
        #expect(rig.rounds.queue.isEmpty)
        rig.begin()
        rig.setSession(true)
        #expect(rig.kernel.grabbed.isEmpty)         // Shift is down
        rig.up(Key.leftShift)
        rig.setSession(true)
        #expect(rig.kernel.grabbed == [Rig.board])
        #expect(rig.kernel.desktop.isNothingDown)
    }

    @Test func emergencyChordCountsAPressThatWasLost() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftCtrl); rig.down(Key.rightCtrl)
        rig.kernel.key(Key.esc, 1, on: Rig.board)
        rig.dropEvents()
        #expect(rig.outcome == .emergency)
        #expect(!rig.gate.isOpen)
    }

    @Test func aKeyboardHeldByAnotherProgramMeansNoSession() {
        let rig = Rig(bindings: Self.rightControlTap, devices: [Rig.board, Rig.second])
        rig.kernel.busy = [Rig.second]
        rig.runtime.onGesture = { rig.sessionActive = true }
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.isEmpty)       // Core never heard of it
        #expect(rig.notes == [.keyboardShared])
        #expect(rig.outcome == .running)
        #expect(rig.kernel.grabbed.isEmpty)
        rig.kernel.busy = []
        rig.tap(Key.rightCtrl)
        #expect(rig.sessionActive && rig.notes.isEmpty)
        #expect(rig.kernel.grabbed == [Rig.board, Rig.second])
    }

    /// Even if Core opened one by itself.
    @Test(arguments: [true, false]) func aSessionWithoutEveryKeyboardEnds(closesWhenAsked: Bool) {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.closesWhenAsked = closesWhenAsked
        rig.sessionActive = true
        rig.read()
        #expect(!rig.sessionActive)
        #expect(rig.outcome == (closesWhenAsked ? .running : .failed(code: LinuxKeyCustody.notOwned)))
        #expect(rig.runtime.disconnects == (closesWhenAsked ? 0 : 1))
        #expect(rig.kernel.grabCount == 0)
    }

    @Test func aKeyOnAKeyboardArpinoNeverTakesEndsTheSession() {
        let rig = Rig()
        rig.attach(Rig.second, isExcluded: true)
        rig.setSession(true)
        rig.tap(Key.mouseLeft, on: Rig.second)      // a click elsewhere
        #expect(rig.sessionActive)
        rig.tap(Key.a, on: Rig.second)
        #expect(!rig.sessionActive)
        #expect(rig.outcome == .running)
        #expect(rig.kernel.grabbed.isEmpty)
    }

    @Test func failedTakeReleasesEverything() {
        let rig = Rig()
        rig.kernel.grabResult = .failed(code: 5)
        rig.setSession(true)
        #expect(rig.outcome == .failed(code: 5))
        #expect(rig.custody.wasForceReleased)
    }

    @Test func failedResendReleasesEverything() {
        let rig = Rig()
        rig.setSession(true)
        rig.kernel.emitWorks = false
        rig.down(Key.leftShift)
        #expect(rig.outcome == .failed(code: 0))
        #expect(rig.kernel.grabbed.isEmpty)
    }

    @Test func swallowedKeyWithMetaHeldMarksMetaAsUsed() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftMeta)
        rig.tap(Key.a)
        rig.up(Key.leftMeta)
        #expect(rig.kernel.desktop.log == ["125 down", "240 down", "240 up", "125 up"])
    }

    @Test func stopTellsTheRuntimeOnceAndReleases() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        rig.engine.stop(disconnectingRuntime: true, emergencyReleaseCommand: nil)
        #expect(rig.runtime.disconnects == 1)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.isNothingDown)
    }

    // MARK: Emergency chord

    @Test func emergencyChordWorksIdleAndInASession() {
        for active in [false, true] {
            let rig = Rig()
            rig.setSession(active)
            rig.down(Key.leftCtrl); rig.down(Key.rightCtrl)
            #expect(rig.outcome == .running)
            rig.down(Key.esc)
            #expect(rig.outcome == .emergency)
            #expect(rig.kernel.grabbed.isEmpty)
            rig.up(Key.esc); rig.up(Key.leftCtrl); rig.up(Key.rightCtrl)
            #expect(rig.kernel.desktop.isNothingDown)
            #expect(rig.runtime.keys.isEmpty)
        }
    }

    @Test func emergencyChordCountsKeysAcrossKeyboardsInAnyOrder() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.down(Key.esc, on: Rig.second); rig.down(Key.rightCtrl); rig.down(Key.leftCtrl, on: Rig.second)
        #expect(rig.outcome == .emergency)
    }

    @Test func emergencyChordNeedsAllThreeAtOnce() {
        let rig = Rig()
        rig.down(Key.leftCtrl); rig.down(Key.esc); rig.up(Key.leftCtrl)
        rig.down(Key.rightCtrl)
        #expect(rig.outcome == .running)
    }

    // MARK: Mouse watch

    @Test func clickDuringTheHoldCancelsTheTap() {
        let rig = Rig(bindings: Self.rightControlTap)
        #expect(!rig.watching)
        rig.down(Key.rightCtrl)
        #expect(rig.watching)
        rig.kernel.pointer(.button(index: 0, isDown: true))
        rig.up(Key.rightCtrl)
        #expect(rig.runtime.gestures.isEmpty)
        #expect(rig.watching)          // until the button is up
        rig.kernel.pointer(.button(index: 0, isDown: false)); rig.read()
        #expect(!rig.watching)
    }

    @Test func tapIsDroppedWhenTheMouseCannotBeWatched() {
        let rig = Rig(bindings: Self.rightControlTap)
        rig.kernel.others[SimulatedKernel.mouse]!.isReadable = false
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.isEmpty)
    }

    // MARK: Any order of events

    /// Random typing on two keyboards, with sessions starting and ending,
    /// late reads, taps around the take, lost events, unplugging, sends and
    /// ungrabs that fail, and the guard stepping in. Whenever a run ends,
    /// Arpino holds nothing at that moment. Whatever happens, once every key
    /// is up and no session is open, the desktop holds no key and Arpino holds
    /// no keyboard. And Core never hears of a release nobody made.
    @Test(arguments: 0..<2000) func nothingIsEverLeftStuck(seed: UInt64) {
        var random = SplitMix(state: seed)
        let rig = Rig(devices: [Rig.board, Rig.second])
        let codes = [Key.a, Key.s, Key.leftShift, Key.leftCtrl, Key.leftMeta, Key.volumeUp, Key.capsLock]
        rig.runtime.consumes = { event in rig.sessionActive && event.physicalKey != "S" }
        var releases: [UInt16: Int] = [:]
        func toggle(_ code: UInt16, on device: LinuxDeviceID) {
            let isDown = rig.kernel.physical[device]?.contains(code) == true
            if isDown { releases[code, default: 0] += 1 }
            rig.kernel.key(code, isDown ? 0 : 1, on: device)
        }
        func settleRun() {
            guard rig.outcome != .running || rig.custody.wasForceReleased else { return }
            #expect(rig.kernel.grabbed.isEmpty)
            #expect(rig.kernel.desktop.down[SimulatedDesktop.arpinoKeyboard]?.isEmpty != false)
            #expect(!rig.gate.isOpen)
            rig.sessionActive = false
            (rig.kernel.emitWorks, rig.kernel.ungrabWorks) = (true, true)
            rig.begin()
        }
        for _ in 0..<200 {
            let device = random.next() % 2 == 0 ? Rig.board : Rig.second
            let code = codes[Int(random.next() % UInt64(codes.count))]
            switch random.next() % 24 {
            case 0, 1, 2: rig.setSession(!rig.sessionActive)
            case 3, 4: rig.read()
            case 5: rig.dropEvents(on: device)
            case 6:
                rig.kernel.duringGrab = { toggle(code, on: device) }
                if random.next() % 2 == 0 { rig.kernel.afterGrab = { toggle(code, on: device) } }
                if random.next() % 4 == 0 { rig.kernel.duringUngrab = { toggle(code, on: device) } }
            case 7 where random.next() % 6 == 0:
                rig.kernel.unplug(device)
                rig.read()
            case 8 where random.next() % 6 == 0: rig.kernel.emitWorks = false
            case 9 where random.next() % 6 == 0: rig.kernel.ungrabWorks = false
            case 10 where random.next() % 6 == 0: rig.rescue()
            default:
                toggle(code, on: device)
                if random.next() % 4 != 0 { rig.read() }
            }
            settleRun()
        }
        (rig.kernel.duringGrab, rig.kernel.afterGrab, rig.kernel.duringUngrab) = (nil, nil, nil)
        (rig.kernel.emitWorks, rig.kernel.ungrabWorks) = (true, true)
        rig.read()
        settleRun()
        rig.setSession(false)
        for device in [Rig.board, Rig.second] {
            for code in rig.kernel.physical[device] ?? [] { toggle(code, on: device); rig.read() }
        }
        rig.setSession(false)
        rig.read()
        #expect(rig.outcome == .running)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.engine.session.pointerWatching == false)
        for (code, name) in [(Key.a, "A up"), (Key.s, "S up")] {
            #expect(rig.runtime.keys.filter { $0 == name }.count <= releases[code, default: 0])
        }
    }
}

struct SplitMix {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
