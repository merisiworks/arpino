import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Synchronization
import Testing

/// A compositor that answers questions about the pointer, late if told so.
private final class Compositor: @unchecked Sendable {
    let lock = NSLock()
    var place: (x: Int32, y: Int32) = (100, 100)
    /// What arrives with a question: the pointer moves before it is answered.
    var onQuestion: ((UInt32) -> Void)?
    var answers = true
    private(set) var questions = 0
    private let thread = DispatchQueue(label: "test.compositor")
    private var made: LinuxCursorInquiry?
    var inquiry: LinuxCursorInquiry { made! }

    init() {
        // The queue keeps the compositor until it has served: a question can
        // still be waiting there when its test is over.
        made = LinuxCursorInquiry(onAsk: { [weak self] in
            guard let self else { return }
            thread.async { self.serve() }
        })
    }

    private func serve() {
        guard lock.withLock({ answers }), let number = inquiry.take() else { return }
        lock.withLock { questions += 1 }
        onQuestion?(number)
        let place = lock.withLock { self.place }
        inquiry.answer(number, x: place.x, y: place.y)
    }
}

@Suite("Linux pointer safety")
struct LinuxOutputSafetyTests {
    typealias W = WindowsMouseInput

    // MARK: Positions

    @Test func aPositionFromBeforeTheQuestionIsNoAnswer() {
        let compositor = Compositor()
        #expect(compositor.inquiry.ask(within: 1)?.x == 100)
        // The pointer already is where the next move goes, but the compositor
        // has fallen silent: what it said before proves nothing now.
        compositor.lock.withLock { compositor.answers = false }
        #expect(compositor.inquiry.ask(reaching: 100, 100, within: 0.05) == nil)
        #expect(compositor.inquiry.ask(within: 0.05) == nil)
    }

    @Test func aPointerAlreadyInPlaceIsAskedAfresh() {
        let compositor = Compositor()
        _ = compositor.inquiry.ask(within: 1)
        #expect(compositor.inquiry.ask(reaching: 100, 100, within: 1) != nil)
        #expect(compositor.questions == 2)
    }

    @Test func aMoveOnItsWayIsAskedForAgain() {
        let compositor = Compositor()
        compositor.onQuestion = { if $0 >= 3 { compositor.place = (7, 8) } }
        let answer = compositor.inquiry.ask(reaching: 7, 8, within: 1)
        #expect(answer?.x == 7 && answer?.y == 8)
        #expect(compositor.questions == 3)
    }

    @Test func aMoveThatNeverArrivesIsReportedAsItIs() {
        let compositor = Compositor()
        let answer = compositor.inquiry.ask(reaching: 7, 8, within: 0.05)
        #expect(answer?.x == 100 && answer?.y == 100)
    }

    @Test func onlyTheNumberThatIsOutCounts() {
        let inquiry = LinuxCursorInquiry(onAsk: {})
        #expect(inquiry.take() == nil)                       // nobody asks
        #expect(!inquiry.answer(1, x: 1, y: 1))              // invented
        #expect(inquiry.ask(within: 0.01) == nil)
        let first = inquiry.take()!
        #expect(inquiry.take() == nil)                       // one at a time
        inquiry.disconnected()                               // the script is gone
        #expect(!inquiry.answer(first, x: 1, y: 1))          // too late
        let second = inquiry.take()!
        #expect(second > first)
        #expect(inquiry.answer(second, x: 1, y: 1))
        #expect(!inquiry.answer(second, x: 2, y: 2))         // once only
    }

    /// The tray has one sentence for it. One slow answer is no reason yet.
    @Test func aCompositorThatKeepsSilentIsReportedOnce() {
        nonisolated(unsafe) var news: [Bool] = []
        nonisolated(unsafe) weak var link: LinuxCursorInquiry?
        let answers = Mutex(false)
        let inquiry = LinuxCursorInquiry(
            onAsk: { if answers.withLock({ $0 }), let number = link?.take() { link?.answer(number, x: 1, y: 1) } },
            onTrouble: { news.append($0) })
        link = inquiry
        for _ in 0..<2 { #expect(inquiry.ask(within: 0.005) == nil) }
        #expect(news.isEmpty)
        for _ in 0..<3 { #expect(inquiry.ask(within: 0.005) == nil) }
        #expect(news == [true])
        answers.withLock { $0 = true }
        for _ in 0..<2 { #expect(inquiry.ask(within: 0.5) != nil) }
        #expect(news == [true, false])
    }

    @Test func anEarlierQuestionsAnswerDoesNotServeALaterOne() {
        // Asked while another question is already out: its answer may have
        // been read before this one was asked.
        let compositor = Compositor()
        let late = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var secondAnswer: (x: Int32, y: Int32)?
        let done = DispatchSemaphore(value: 0)
        compositor.onQuestion = { number in
            guard number == 1 else { compositor.place = (5, 5); return }
            Thread {
                secondAnswer = compositor.inquiry.ask(within: 1)
                done.signal()
            }.start()
            usleep(20_000)
            late.signal()
        }
        #expect(compositor.inquiry.ask(within: 1) != nil)
        late.wait()
        #expect(done.wait(timeout: .now() + 2) == .success)
        #expect(secondAnswer?.x == 5)
    }

    // MARK: The gate

    private func rig() -> (SimulatedMouse, LinuxOutputGate, LinuxPointerSubmission, WindowsPointerDevice) {
        let mouse = SimulatedMouse(layout: LinuxDisplayLayout(outputs: [LinuxOutput(
            name: "TEST-1", modeWidth: 1920, modeHeight: 1080,
            logicalX: 0, logicalY: 0, logicalWidth: 1920, logicalHeight: 1080)])!)
        let gate = LinuxOutputGate()
        let pointer = LinuxPointerSubmission(
            port: mouse.port, gate: gate, cursor: mouse, layout: { mouse.layout },
            readingLimit: 0.05, confirmationLimit: 0.05)
        return (mouse, gate, pointer, pointer.device())
    }
    private let move = W(dx: 30_000, dy: 30_000, flags: W.MOUSEEVENTF_MOVE | W.MOUSEEVENTF_ABSOLUTE, extraInfo: 0)
    private let down = W(flags: W.MOUSEEVENTF_LEFTDOWN, extraInfo: 0), up = W(flags: W.MOUSEEVENTF_LEFTUP, extraInfo: 0)
    private let wheel = W(mouseData: 120, flags: W.MOUSEEVENTF_WHEEL, extraInfo: 0)

    @Test func aClosedGateStopsEverythingButReleases() {
        let (mouse, gate, _, device) = rig()
        _ = device.isOutputPermitted()
        for record in [move, down, wheel] { #expect(!device.send(record)) }
        #expect(mouse.sent.isEmpty)
        gate.authorise(startedAt: gate.epoch)
        _ = device.isOutputPermitted()
        for record in [move, wheel, down] { #expect(device.send(record)) }
        gate.revoke()
        for record in [move, down, wheel] { #expect(!device.send(record)) }
        #expect(device.send(up))
        #expect(mouse.sent == ["move", "wheel", "down", "up"])
    }

    @Test func aNewMoveDuringConfirmationRevokesTheOldReading() throws {
        let (mouse, gate, _, device) = rig()
        gate.authorise(startedAt: gate.epoch)
        #expect(device.isOutputPermitted())
        #expect(device.send(move))
        let previous = try #require(device.cursorPixel())
        let next = W(dx: 40_000, dy: 30_000, flags: W.MOUSEEVENTF_MOVE | W.MOUSEEVENTF_ABSOLUTE, extraInfo: 0)
        mouse.setOnNextReading { _ = device.send(next) }
        #expect(device.cursorPixelNear(previous) == nil)
        #expect(mouse.sent == ["move", "move"])
        #expect(device.cursorPixel() != previous)
    }

    @Test func aPressPreparedBeforeARevocationStaysRefused() {
        let (mouse, gate, _, device) = rig()
        gate.authorise(startedAt: gate.epoch)
        _ = device.isOutputPermitted()     // the click is planned
        gate.revoke()
        gate.authorise(startedAt: gate.epoch)
        #expect(!device.send(down))
        _ = device.isOutputPermitted()
        #expect(device.send(down))
        #expect(mouse.sent == ["down"])
    }

    @Test func aStartDoesNotUndoALaterRevocation() {
        let gate = LinuxOutputGate()
        let epoch = gate.epoch
        gate.revoke()                       // while the start is on its way
        #expect(!gate.authorise(startedAt: epoch))
        #expect(!gate.isOpen)
        #expect(gate.authorise(startedAt: gate.epoch))
    }

    @Test func aRefusedSecondPressCannotEraseTheFirstPressFromShutdownCleanup() {
        let (mouse, gate, pointer, device) = rig()
        gate.authorise(startedAt: gate.epoch)
        #expect(device.isOutputPermitted())
        #expect(device.send(down))
        #expect(!device.send(down))
        gate.revoke()
        #expect(!device.send(down))
        pointer.releaseButtons()
        #expect(mouse.sent == ["down", "up"])
        #expect(!mouse.isPressed)
    }

    @Test(arguments: [PointerButton.primary, .secondary, .middle, .back, .forward])
    func aLateCoreReleaseAfterInputShutdownDoesNotWriteToTheReplacementMouse(_ button: PointerButton) {
        let (mouse, gate, pointer, device) = rig()
        let planner = WindowsPointerInputPlanner(marker: 1, desktop: mouse.layout.desktop, buttonsSwapped: false)
        let down = planner.button(button, isDown: true), up = planner.button(button, isDown: false)
        gate.authorise(startedAt: gate.epoch)
        #expect(device.isOutputPermitted())
        #expect(device.send(down))
        let other: PointerButton = button == .back ? .forward : .back
        #expect(device.send(planner.button(other, isDown: false)))
        #expect(mouse.sent == ["down"])
        gate.revoke()
        pointer.releaseButtons()
        #expect(!mouse.isPressed)
        pointer.remove()
        #expect(pointer.restore())
        gate.authorise(startedAt: gate.epoch)
        #expect(device.send(up))
        #expect(mouse.sent == ["down", "up"])
        #expect(device.isOutputPermitted())
        #expect(device.send(down) && device.send(up))
        #expect(mouse.sent == ["down", "up", "down", "up"])
    }

    @Test func aReleaseThatFailsRemovesTheMouse() {
        let (mouse, gate, pointer, device) = rig()
        gate.authorise(startedAt: gate.epoch)
        _ = device.isOutputPermitted()
        #expect(device.send(down))
        mouse.setWorks(false)
        pointer.releaseButtons()
        #expect(!mouse.isPressed)
        // Core may still ask for the release: the kernel has done it.
        #expect(device.send(up))
        #expect(!device.send(move))
        #expect(device.facts() != nil && !device.isOutputPermitted())
        mouse.setWorks(true)
        #expect(pointer.restore())
        _ = device.isOutputPermitted()
        #expect(device.send(down) && device.send(up))
        #expect(mouse.sent == ["down", "up", "down", "up"])
    }

    @Test func aFailedReleaseFromCoreIsMadeGoodToo() {
        let (mouse, gate, _, device) = rig()
        gate.authorise(startedAt: gate.epoch)
        _ = device.isOutputPermitted()
        #expect(device.send(down))
        mouse.setWorks(false)
        #expect(device.send(up))
        #expect(!mouse.isPressed)
    }

    @Test func buttonsComeUpWhileAWriteIsStuck() {
        let (mouse, gate, pointer, device) = rig()
        gate.authorise(startedAt: gate.epoch)
        _ = device.isOutputPermitted()
        #expect(device.send(down))
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        mouse.setBeforeWrite { entered.signal(); _ = resume.wait(timeout: .now() + 3) }
        let move = move
        let finished = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var moved = true
        Thread {
            _ = device.isOutputPermitted()
            moved = device.send(move)
            finished.signal()
        }.start()
        #expect(entered.wait(timeout: .now() + 2) == .success)
        let start = Date()
        pointer.releaseButtons()
        #expect(-start.timeIntervalSinceNow < 0.3)
        #expect(!mouse.isPressed)
        resume.signal()
        finished.wait()
        #expect(!moved)
        #expect(mouse.sent == ["down", "up"])
    }

    /// Otherwise a key that is down when the gate closes could only come up by
    /// removing the keyboard.
    @Test func lettingAKeyGoNeverAsks() {
        let gate = LinuxOutputGate()
        gate.authorise(startedAt: gate.epoch)
        let epoch = gate.epoch
        gate.revoke()
        #expect(gate.submit(LinuxKeyEmission(Key.a, isDown: true), plannedIn: epoch, removing: {}) { true } == .refused)
        #expect(gate.submit(LinuxKeyEmission(Key.a, isDown: false), plannedIn: epoch, removing: {}) { true } == .sent)
    }

    /// The input thread sends keys on. A mouse write that hangs must not keep
    /// it from hearing the emergency keys.
    @Test func aKeyWaitsOnlyShortlyForAMouseWriteThatHangs() {
        let gate = LinuxOutputGate()
        gate.authorise(startedAt: gate.epoch)
        let epoch = gate.epoch, entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        Thread {
            _ = gate.submit(plannedIn: epoch, removing: {}) {
                entered.signal()
                return resume.wait(timeout: .now() + 2) == .success
            }
            finished.signal()
        }.start()
        #expect(entered.wait(timeout: .now() + 2) == .success)
        let start = Date()
        let result = gate.submit(LinuxKeyEmission(Key.leftCtrl, isDown: true), plannedIn: epoch, removing: {}) { true }
        #expect(result == .failed)
        #expect(-start.timeIntervalSinceNow < 0.3)
        resume.signal()
        finished.wait()
    }

    // MARK: Rescue

    /// The names of what was cut, from any thread.
    private final class Cuts: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        func add(_ name: String) { lock.withLock { names.append(name) } }
        var sorted: [String] { lock.withLock { names.sorted() } }
    }

    @Test func whatIsAddedAfterARescueIsTakenAwayAtOnce() {
        let cuts = Cuts()
        let rescue = LinuxRescue { cuts.add("0 output") }
        rescue.add { cuts.add("1 keyboard") }
        rescue.add { cuts.add("2 mouse") }
        rescue.fire()
        rescue.fire()
        #expect(cuts.sorted == ["0 output", "1 keyboard", "2 mouse"])
        rescue.add { cuts.add("3 late") }
        #expect(cuts.sorted.count == 4)
    }

    /// S3: a device the kernel is slow with holds up neither the others nor
    /// whoever called.
    @Test func aSlowDeviceDoesNotDelayTheOthers() {
        let cuts = Cuts(), resume = DispatchSemaphore(value: 0)
        let rescue = LinuxRescue()
        rescue.add { resume.wait(); cuts.add("slow") }
        rescue.add { cuts.add("quick") }
        let start = Date()
        rescue.fire()
        #expect(-start.timeIntervalSinceNow < 0.6)
        #expect(cuts.sorted == ["quick"])
        resume.signal()
    }

    // MARK: The guard

    private func now() -> @Sendable () -> UInt64 { { DispatchTime.now().uptimeNanoseconds } }

    @Test func theGuardStepsInWithinASecond() {
        for lane in [LinuxStuckGuard.Lane.keys, .pointer] {
            let stuck = DispatchSemaphore(value: 0)
            let guardian = LinuxStuckGuard(now: now())
            let start = Date()
            guardian.begin(lane)
            guardian.arm(lane, LinuxRescue { stuck.signal() })
            #expect(stuck.wait(timeout: .now() + 2) == .success)
            let elapsed = -start.timeIntervalSinceNow
            #expect(elapsed > 0.45 && elapsed < 0.9)
            guardian.finish()
        }
    }

    @Test func theGuardLeavesWorkingThreadsAlone() {
        nonisolated(unsafe) var fired = 0
        let guardian = LinuxStuckGuard(now: now())
        guardian.arm(.keys, LinuxRescue { fired += 1 })
        for _ in 0..<9 { guardian.begin(.keys); usleep(80_000) }  // each step is quick
        guardian.end(.keys)
        usleep(700_000)                                             // waiting is no step
        guardian.arm(.keys, nil)
        guardian.begin(.keys)
        usleep(700_000)                                             // nothing is held
        #expect(fired == 0)
        guardian.finish()
    }

    @Test(arguments: ["write of a key", "write of the mouse", "Core"])
    func everythingIsFreeWithinASecondWhateverIsStuck(where place: String) throws {
        let app = try AppRig()
        let resume = DispatchSemaphore(value: 0), entered = DispatchSemaphore(value: 0)
        defer { for _ in 0..<4 { resume.signal() } }
        let block: @Sendable () -> Void = { entered.signal(); _ = resume.wait(timeout: .now() + 3) }
        #expect(app.openGrid())
        app.edge(Key.leftShift, true)               // sent on by Arpino's keyboard
        #expect(!app.kernel.desktop.isNothingDown && !app.kernel.grabbed.isEmpty)
        let guardian = LinuxStuckGuard(now: now())
        defer { guardian.finish() }
        guardian.arm(.keys, app.rescuer)
        switch place {
        case "write of a key": app.kernel.beforeEmit = block
        case "write of the mouse": app.mouse.setBeforeWrite(block)
        default: app.blockInCore = block
        }
        let start = Date()
        Thread {
            guardian.begin(.keys)
            if place == "write of the mouse" {
                app.onKeys { app.pointer.releaseButtonsAfterPressing(app.gate) }
            } else {
                app.edge(Key.volumeUp, true)
            }
        }.start()
        #expect(entered.wait(timeout: .now() + 2) == .success)
        #expect(app.eventually(1) {
            app.kernel.lock.withLock { app.kernel.grabbed.isEmpty }
                && app.kernel.lock.withLock { app.kernel.desktop.down[SimulatedDesktop.arpinoKeyboard] == nil }
                && !app.mouse.isPressed
        })
        #expect(-start.timeIntervalSinceNow < 1)
        #expect(!app.gate.isOpen)
        for _ in 0..<4 { resume.signal() }
        app.settle()
        #expect(app.kernel.grabbed.isEmpty && app.mouse.clicks == 0)
    }
}

private extension LinuxPointerSubmission {
    /// A press that gets stuck on its way out.
    func releaseButtonsAfterPressing(_ gate: LinuxOutputGate) {
        let device = device()
        _ = device.isOutputPermitted()
        _ = device.send(WindowsMouseInput(flags: WindowsMouseInput.MOUSEEVENTF_LEFTDOWN, extraInfo: 0))
    }
}
