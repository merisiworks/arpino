import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing

/// One test or more for each fault the independent review found.
@Suite("Faults found in review")
struct ReviewFindingsTests {
    // MARK: With the whole app

    @Test func theWholeAppClicksWhenNothingIsWrong() throws {
        let app = try AppRig()
        #expect(app.openGrid())
        app.chooseAlmost()
        #expect(app.mouse.clicks == 0)
        app.edge(Key.d, false)
        #expect(app.eventually { app.mouse.sent == ["move", "down", "up"] })
    }

    @Test func noClickFollowsTheEmergencyKeys() throws {
        let app = try AppRig()
        #expect(app.openGrid())
        app.chooseAlmost()
        let parked = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        app.mouse.setOnReading { [mouse = app.mouse] in
            mouse.setOnReading(nil)
            parked.signal()
            _ = resume.wait(timeout: .now() + 2)
        }
        app.edge(Key.d, false)
        #expect(parked.wait(timeout: .now() + 2) == .success)
        for code in [Key.leftCtrl, Key.rightCtrl, Key.esc] { app.edge(code, true) }
        #expect(app.outcome == .emergency)
        // The UI thread has not heard of it yet; the move is confirmed now.
        resume.signal()
        app.settle()
        #expect(app.mouse.clicks == 0)
    }

    @Test func unpluggingWithTheLastGridKeyDownClicksNothing() throws {
        let app = try AppRig()
        #expect(app.openGrid())
        app.chooseAlmost()
        app.kernel.unplug(Rig.board)
        app.read()
        app.settle()
        #expect(app.mouse.clicks == 0)
        #expect(app.phase != .previewing)
    }

    @Test func aLostReleaseOfTheLastGridKeyClicksNothing() throws {
        let app = try AppRig()
        #expect(app.openGrid())
        app.chooseAlmost()
        app.kernel.key(Key.d, 0, on: Rig.board)
        app.kernel.loseEvents(of: Rig.board)
        app.read()
        app.settle()
        #expect(app.mouse.clicks == 0)
        #expect(app.phase != .previewing)
    }

    @Test func aLetterPressedBeforeTheTakeBelongsToTheDesktop() throws {
        let app = try AppRig()
        app.edge(Key.rightCtrl, true)
        app.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        app.kernel.key(Key.a, 1, on: Rig.board)     // the desktop has it already
        app.read()
        app.edge(Key.a, false)
        app.settle()
        // So the grid stays closed, for good: the next letter is typed as well.
        #expect(app.phase == .ready)
        app.tap(Key.s)
        #expect(app.kernel.desktop.log == ["97 down", "97 up", "30 down", "30 up", "31 down", "31 up"])
        #expect(app.openGrid())
    }

    @Test func aKeyboardThatCannotBeTakenDoesNotClick() throws {
        let app = try AppRig()
        app.kernel.grabResult = .busy
        app.tap(Key.rightCtrl)
        for code in AppRig.grid { app.tap(code) }
        app.settle()
        #expect(app.mouse.clicks == 0)
    }

    @Test func aMouseButtonOnTheKeyboardEndsTheSession() throws {
        let app = try AppRig()
        #expect(app.openGrid())
        app.tap(Key.mouseLeft)
        for code in AppRig.grid { app.tap(code) }
        app.settle()
        #expect(app.mouse.clicks == 0)
    }

    // MARK: Custody

    @Test func askingWhatIsHeldLosesNoKey() {
        let rig = Rig()
        rig.setSession(true)
        rig.runtime.consumes = { _ in false }
        rig.kernel.key(Key.a, 1, on: Rig.board)     // waits unread
        rig.setSession(false)                        // asks what is held
        rig.read()
        rig.up(Key.a)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.grabbed.isEmpty)
    }

    @Test func aDropFollowedByWaitingEventsLeavesNothingDown() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        rig.kernel.loseEvents(of: Rig.board)
        rig.kernel.key(Key.leftShift, 0, on: Rig.board)     // waits unread
        rig.read()
        #expect(rig.outcome != .running)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.grabbed.isEmpty)
    }

    /// The one case that could leave a key stuck in the desktop. It gets the
    /// release at once, also when the keyboard can only be taken back by force.
    @Test(arguments: [true, false]) func aTapAroundTheTakeIsCompletedAtOnce(ungrabWorks: Bool) {
        let rig = Rig()
        rig.kernel.ungrabWorks = ungrabWorks
        rig.kernel.duringGrab = { rig.kernel.key(Key.leftShift, 1, on: Rig.board) }
        rig.kernel.afterGrab = { rig.kernel.key(Key.leftShift, 0, on: Rig.board) }
        rig.setSession(true)
        #expect(!rig.sessionActive)
        #expect(rig.outcome == (ungrabWorks ? .running : .failed(code: LinuxKeyCustody.couldNotGiveBack)))
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.log == ["42 down", "42 up"])
    }

    /// Its release came during the step back, so the desktop may have it.
    @Test func aReleaseTheDesktopSawIsNotMadeUp() {
        let rig = Rig()
        rig.kernel.duringGrab = { rig.kernel.key(Key.a, 1, on: Rig.board) }
        rig.kernel.duringUngrab = { rig.kernel.key(Key.a, 0, on: Rig.board) }
        rig.setSession(true)
        #expect(rig.outcome == .running)
        rig.read()
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
        #expect(rig.kernel.grabbed.isEmpty)
    }

    /// The key is up already, but its release is handed over a moment later.
    @Test func aReleaseOnItsWayIsWaitedFor() {
        let rig = Rig()
        rig.kernel.duringGrab = { rig.kernel.key(Key.a, 1, on: Rig.board) }
        rig.kernel.duringUngrab = {
            rig.kernel.handsOver = false
            rig.kernel.key(Key.a, 0, on: Rig.board)
        }
        rig.setSession(true)
        rig.read()
        #expect(rig.outcome == .running)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up"])
    }

    @Test func aReleaseThatCouldNotBeSentIsNotForgotten() {
        let rig = Rig()
        rig.setSession(true)
        rig.down(Key.leftShift)
        rig.kernel.emitWorks = false
        rig.up(Key.leftShift)
        #expect(rig.outcome != .running)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.grabbed.isEmpty)
    }

    @Test func aKeyboardThatCannotBeGivenBackIsClosed() {
        let rig = Rig()
        rig.setSession(true)
        rig.kernel.ungrabWorks = false
        rig.setSession(false)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.outcome != .running)
    }

    // MARK: Second review

    /// B1: Shift was sent on, then the kernel dropped events. Whatever happens
    /// to the keyboard's own record, the desktop gets Shift back.
    @Test func aModifierSentOnComesUpWhenEventsAreLost() {
        for active in [true, false] {
            let rig = Rig()
            rig.setSession(true)
            rig.down(Key.leftShift)
            rig.setSession(active)      // still held: Shift is down
            rig.kernel.key(Key.leftShift, 0, on: Rig.board)
            rig.kernel.key(Key.a, 1, on: Rig.board)
            let sent = rig.kernel.emitted.count
            rig.dropEvents()
            #expect(rig.kernel.desktop.isNothingDown || rig.kernel.physical[Rig.board] == [Key.a])
            #expect(rig.kernel.desktop.down[SimulatedDesktop.arpinoKeyboard]?.isEmpty != false)
            #expect(rig.kernel.grabbed.isEmpty)
            #expect(rig.kernel.emitted.dropFirst(sent).allSatisfy { !$0.isDown })
        }
    }

    /// B2: a press that passed its check but has not been written yet.
    @Test(arguments: [true, false]) func noPressFollowsACompletedRevocation(resumesInTime: Bool) {
        let gate = LinuxOutputGate()
        let epoch = gate.epoch
        gate.authorise(startedAt: epoch)
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var isRevoked = false, isRemoved = false, pressedLate = false
        Thread {
            _ = gate.submit(plannedIn: epoch, removing: { isRemoved = true }) {
                entered.signal()
                resume.wait()
                if isRevoked, !isRemoved { pressedLate = true }
                return true
            }
            done.signal()
        }.start()
        entered.wait()
        if resumesInTime {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { resume.signal() }
        }
        let start = Date()
        gate.revoke()
        isRevoked = true
        #expect(-start.timeIntervalSinceNow < 0.2)
        #expect(isRemoved == !resumesInTime)
        resume.signal()
        done.wait()
        #expect(!pressedLate)
        // A later run is not held up by a write that never came back.
        gate.authorise(startedAt: gate.epoch)
        #expect(gate.submit(plannedIn: gate.epoch, removing: {}) { true } == .sent)
        #expect(gate.submit(plannedIn: epoch, removing: {}) { true } == .refused)
    }

    /// B3: Ctrl and a click, all read in one go because the reader was late.
    @Test func aClickInTheSameBatchCancelsTheTap() {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap)
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        rig.kernel.pointer(.button(index: 0, isDown: true))
        rig.kernel.pointer(.button(index: 0, isDown: false))
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        rig.read()
        #expect(rig.runtime.gestures.isEmpty)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    @Test func aClickBeforeTheTapDoesNotCancelIt() {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap)
        rig.kernel.pointer(.button(index: 0, isDown: true))
        rig.kernel.pointer(.button(index: 0, isDown: false))
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    @Test func aTapThatIsReadLateIsCancelled() {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap)
        rig.down(Key.rightCtrl)
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        rig.kernel.time += 60_000_000
        rig.read()
        #expect(rig.runtime.gestures.isEmpty)
    }

    /// B4: the same key on two keyboards, one of which was down first.
    @Test func keysHeldAcrossTwoKeyboardsNeverMeet() {
        let rig = Rig(devices: [Rig.board, Rig.second])
        rig.down(Key.volumeUp, on: Rig.second)
        rig.setSession(true)
        rig.down(Key.volumeUp)
        #expect(!rig.sessionActive)
        rig.up(Key.volumeUp)
        rig.up(Key.volumeUp, on: Rig.second)
        #expect(rig.kernel.emitted.isEmpty)
        #expect(rig.kernel.desktop.isNothingDown)
    }

    /// S1: whatever is typed around the hand-back is typed at most once.
    @Test func nothingTypedAroundTheHandBackIsTypedTwice() {
        let rig = Rig()
        rig.setSession(true)
        rig.runtime.consumes = { _ in false }
        rig.kernel.duringUngrab = {
            rig.kernel.key(Key.a, 1, on: Rig.board)
            rig.kernel.key(Key.a, 0, on: Rig.board)
        }
        rig.setSession(false)
        rig.read()
        rig.tap(Key.s)
        #expect(rig.kernel.desktop.log == ["30 down", "30 up", "31 down", "31 up"])
        #expect(rig.kernel.emitted.isEmpty)
    }

    /// S2: the rescue of an old run is late, and a new one has begun.
    @Test func aLateRescueCannotReachTheNextRun() {
        let rig = Rig()
        rig.setSession(true)
        let old = rig.rescuer
        rig.kernel.removeOutput()
        rig.begin()
        rig.setSession(true)
        old.fire()
        rig.down(Key.leftShift)
        #expect(rig.outcome == .running)
        #expect(rig.gate.isOpen)
        #expect(rig.kernel.emitted == [LinuxKeyEmission(Key.leftShift, isDown: true)])
    }

    /// S7: the emergency keys are held already when listening starts.
    @Test func emergencyKeysHeldAtTheStartMeanStop() {
        let rig = Rig(held: [Key.leftCtrl, Key.rightCtrl, Key.esc])
        #expect(rig.outcome == .emergency)
        #expect(!rig.gate.isOpen)
        #expect(rig.custody.wasForceReleased)
    }

    /// M: a letter typed while the first answer about the cursor is slow.
    @Test func aLetterTypedWhileTheCursorIsAskedForGoesToTheGrid() throws {
        let app = try AppRig()
        app.mouse.setOnNextReading { [kernel = app.kernel] in
            usleep(20_000)
            kernel.key(Key.a, 1, on: Rig.board)
            usleep(20_000)
        }
        app.tap(Key.rightCtrl)
        app.edge(Key.a, false)
        app.tap(Key.s); app.tap(Key.d)
        #expect(app.eventually { app.mouse.sent == ["move", "down", "up"] })
        #expect(app.kernel.desktop.log == ["97 down", "97 up"])
    }

    @Test func aKeyOnAnotherKeyboardWaitsForTheWholeApp() throws {
        let app = try AppRig(devices: [Rig.board, Rig.second])
        #expect(app.openGrid())
        #expect(app.kernel.grabbed == [Rig.board, Rig.second])
        app.tap(Key.esc)
        #expect(app.phase != .previewing)
        app.kernel.busy = [Rig.second]
        app.tap(Key.rightCtrl)
        #expect(app.phase != .previewing)
        #expect(app.outcome == .running)
        // It becomes busy later, and only shows when a session is open.
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func rescueDoesNotWaitForAStuckWrite() {
        let rig = Rig()
        rig.setSession(true)
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        rig.kernel.beforeEmit = { entered.signal(); _ = resume.wait(timeout: .now() + 3) }
        rig.kernel.key(Key.leftShift, 1, on: Rig.board)
        let finished = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let unsafeRig = rig
        Thread { unsafeRig.read(); finished.signal() }.start()
        #expect(entered.wait(timeout: .now() + 2) == .success)
        let released = DispatchSemaphore(value: 0)
        Thread { unsafeRig.rescue(); released.signal() }.start()
        #expect(released.wait(timeout: .now() + 0.5) == .success)
        #expect(rig.kernel.lock.withLock { rig.kernel.grabbed.isEmpty })
        resume.signal()
        _ = finished.wait(timeout: .now() + 3)
        #expect(rig.kernel.desktop.isNothingDown)
        #expect(rig.kernel.grabbed.isEmpty)
    }

    // MARK: Third review

    /// 1: the release is read late, and a key on the other keyboard is down.
    @Test func aKeyHeldElsewhereLeavesNoGridOnScreen() throws {
        let app = try AppRig(devices: [Rig.board, Rig.second])
        app.edge(Key.rightCtrl, true)
        app.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        usleep(18_000)
        app.kernel.key(Key.volumeUp, 1, on: Rig.second)
        app.read()
        app.settle()
        #expect(app.phase == .ready)
        app.tap(Key.a)
        app.edge(Key.volumeUp, false, on: Rig.second)
        app.settle()
        #expect(app.phase == .ready)
        #expect(app.kernel.grabbed.isEmpty)
        #expect(app.kernel.desktop.log.suffix(3) == ["30 down", "30 up", "115 up"])
    }

    /// 2: dragging with Space, and a new keyboard has its Space down already.
    @Test func aKeyboardPluggedInWithSpaceDownEndsTheDrag() throws {
        let app = try AppRig()
        #expect(app.openGrid())
        app.tap(Key.m)
        usleep(150_000)
        app.edge(Key.space, true)
        #expect(app.eventually { app.mouse.isPressed })
        app.kernel.plug(Rig.second, held: [Key.space])
        app.read()
        #expect(!app.gate.isOpen)
        #expect(app.eventually { !app.mouse.isPressed })
        #expect(app.eventually { app.phase != .previewing })
        #expect(app.kernel.grabbed.isEmpty)
        #expect(app.kernel.desktop.down[Rig.second]?.isEmpty != false)
    }

    /// Found by the random schedules: two taps read at once, and the kernel
    /// notes only at the end that it dropped what the wheel did meanwhile. The
    /// first tap is given up for it, and the second must be as well.
    @Test func aLossCountsForEveryTapThatWaits() {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap, devices: [Rig.board])
        for value in [1, 0, 1, 0] as [Int32] { rig.kernel.key(Key.rightCtrl, value, on: Rig.board) }
        rig.kernel.pointer(nil)
        rig.read()
        rig.read()
        #expect(rig.runtime.gestures.isEmpty)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    /// 4: whatever else happens from the press to the release, wherever.
    @Test(arguments: ["button", "key on the mouse", "same moment as the press", "same moment as the release",
                      "events lost, noted later", "press read late", "same key elsewhere", "mouse plugged in"])
    func aTapThatWasNotAloneOpensNothing(what: String) {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap, devices: [Rig.board, Rig.second])
        let kernel = rig.kernel
        switch what {
        case "same moment as the press": kernel.pointer(.scroll); kernel.nextIsTied = true
        case "same key elsewhere": rig.down(Key.rightCtrl, on: Rig.second)
        default: break
        }
        kernel.key(Key.rightCtrl, 1, on: Rig.board)
        switch what {
        case "press read late": kernel.time += 60_000_000
        case "mouse plugged in": kernel.time += 1000; kernel.plug(51, isKeyboard: false)
        case "events lost, noted later": break
        default: rig.read()
        }
        switch what {
        case "button": kernel.pointer(.button(index: 0, isDown: true)); kernel.pointer(.button(index: 0, isDown: false))
        case "key on the mouse": kernel.pointer(.scroll)
        case "same moment as the release": kernel.pointer(.scroll); kernel.nextIsTied = true
        default: break
        }
        kernel.key(Key.rightCtrl, 0, on: Rig.board)
        if what == "events lost, noted later" { kernel.pointer(nil) }
        rig.read()
        if what == "same key elsewhere" { rig.up(Key.rightCtrl, on: Rig.second) }
        #expect(rig.runtime.gestures.isEmpty)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    /// The tap waited to be read when another keyboard was found. What was
    /// typed on that one before it was opened, nobody can know.
    @Test func aTapFromBeforeAKeyboardWasOpenedOpensNothing() {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap)
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        rig.kernel.plug(Rig.second)
        rig.read()
        #expect(rig.runtime.gestures.isEmpty)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    /// The press is handed over so late that a letter typed after it has been
    /// decided on already.
    @Test func aPressThatComesInTheWrongOrderBeginsNoTap() {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap, devices: [Rig.board, Rig.second])
        rig.kernel.handsOver = false
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        let late = rig.kernel.time
        rig.kernel.holdsBack = [Rig.board]
        rig.kernel.handsOver = true
        rig.tap(Key.a, on: Rig.second)
        #expect(rig.kernel.time > late)
        rig.kernel.holdsBack = []
        rig.read()
        rig.up(Key.rightCtrl)
        #expect(rig.runtime.gestures.isEmpty)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    /// Shift was down before Arpino began to listen. What is typed next is not
    /// the letter alone, so it cannot be taken for another key combination.
    @Test func aModifierHeldSinceBeforeTheStartCounts() {
        let rig = Rig(held: [Key.leftShift])
        var seen: [Set<PortableModifier>] = []
        rig.runtime.onKey = { if $0.phase == .down { seen.append($0.modifiers) } }
        rig.tap(Key.a)
        rig.up(Key.leftShift)
        rig.tap(Key.a)
        #expect(seen == [[.shift], []])
    }

    /// Whoever asks, not only the call that ends the session.
    @Test func nobodyOwnsEveryKeyboardWhileOneCannotBeRead() {
        let rig = Rig()
        rig.setSession(true)
        #expect(rig.custody.ownsEveryKeyboard)
        rig.custody.unreadable = ["event9"]
        #expect(!rig.custody.ownsEveryKeyboard)
    }

    /// Events the kernel dropped before the tap are none of its business. While
    /// nobody reads the mice that happens all the time.
    @Test func eventsLostBeforeTheTapDoNotMatter() {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap)
        rig.kernel.pointer(nil)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    /// 5: Shift goes down just before the first keyboard is taken and comes up
    /// just after, and then the second keyboard cannot be taken.
    @Test(arguments: [true, false], [true, false])
    func aTakeThatFailsHalfwayLeavesNoKeyDown(ungrabWorks: Bool, completionWorks: Bool) {
        let rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap, devices: [Rig.board, Rig.second])
        rig.kernel.busy = [Rig.second]
        (rig.kernel.ungrabWorks, rig.kernel.completionWorks) = (ungrabWorks, completionWorks)
        rig.kernel.duringGrab = { rig.kernel.key(Key.leftShift, 1, on: Rig.board) }
        rig.kernel.afterGrab = { rig.kernel.key(Key.leftShift, 0, on: Rig.board) }
        rig.tap(Key.rightCtrl)
        #expect(rig.kernel.grabbed.isEmpty)
        #expect(rig.kernel.desktop.isNothingDown == completionWorks)
        guard !completionWorks else { return }
        // It could not be repaired: that is said, kept, and tried again.
        #expect(rig.outcome != .running)
        rig.kernel.busy = []
        rig.kernel.ungrabWorks = true
        rig.begin()
        #expect(rig.notes == [.deviceUnreadable])
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.isEmpty)
        rig.kernel.completionWorks = true
        rig.read()
        #expect(rig.notes.isEmpty && rig.kernel.desktop.isNothingDown)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }
}
