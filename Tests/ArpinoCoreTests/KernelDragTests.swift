import Testing
@testable import ArpinoCore

/// A drag is a press, its moves and a release. The kernel ties them together with an owner. The runtime gets the owner
/// when the button is down, and every later step must name it.
@Suite("How a drag holds its button")
struct KernelDragTests {
    // MARK: One drag

    @Test("A drag presses its button, moves and lets go. Free Mode then stays open for the next one",
          arguments: PointerButton.allCases)
    func wholeDrag(button: PointerButton) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer)
        for _ in 1...2 {
            let owner = try session.pickUp(button)
            #expect(pointer.heldButtons == [button] && !owner.isPickup)
            #expect(try session.drag(.move(owner: owner, target: .somewhere)).outcome == .moved(owner))
            #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        }
        let drag: [PointerEffectPrimitive] = [.buttonDown(button), .move(to: .somewhere), .buttonUp(button)]
        #expect(pointer.primitives == drag + drag && session.kernel.hasOpenMode())
    }

    @Test("A step that does not belong to the drag is refused, and the drag goes on", arguments: Intruder.allCases)
    private func intruder(_ intruder: Intruder) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), owner = try session.pickUp()
        #expect(try session.drag(intruder.step(next: owner)).outcome == .rejected(.invalidRequest))
        #expect(pointer.heldButtons == [.primary])
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }

    @Test("An earlier session cannot move the drag or let go of its button, and the drag goes on", arguments: [
        DragPart.move, .release,
    ])
    func earlierSession(part: DragPart) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), earlier = session.token
        session.kernel.forceFailOpen()
        try session.reopen()
        let owner = try session.pickUp()
        let step = PointerDragRequest(
            session: earlier, generations: session.nextGenerations(),
            operation: part == .move ? .move(owner: owner, target: .somewhere) : .release(owner: owner))
        #expect(try session.send(step).first().outcome == .rejected(.staleLease))
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }

    /// The runtime forgets keys that have waited. A second press of the same key can be one of them.
    @Test("The key that holds the button keeps its press, whatever later events of that key are forgotten")
    func forgottenEvents() throws {
        let pointer = FakePointer(), session = try KernelSession(output: pointer), kernel = session.kernel
        let owner = try session.pickUp(with: "Space")
        kernel.forget([.up("Space"), .down("Space"), .up("Space")])
        #expect(kernel.holdsMouseButton("Space"))
        #expect(kernel.release("Space").intent == .freeModeButton(.primary, isHeld: false))
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    }

    @Test("The owner of the last drag cannot touch the next one")
    func earlierOwner() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), earlier = try session.pickUp()
        #expect(try session.drag(.release(owner: earlier)).outcome == .released(earlier))
        let owner = try session.pickUp()

        #expect(try session.drag(.release(owner: earlier)).outcome == .rejected(.invalidRequest))
        session.kernel.retryRelease()
        session.kernel.drainPointerCleanupForTests()
        #expect(pointer.heldButtons == [.primary])
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    }

    @Test("While a drag holds its button, the kernel takes no click, move or scroll, and the drag goes on")
    func nothingElse() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), owner = try session.pickUp()
        let request = session.request(.moveOnly(target: .somewhere), completionPolicy: .continueFreeModeSession)
        #expect(!session.kernel.armPointerEffect(request))
        #expect(try session.kernel.startPointerEffect(request).first() == .refused(request, .staleLease))
        #expect(try session.drag(.move(owner: owner, target: .somewhere)).outcome == .moved(owner))
    }

    // MARK: Which steps the kernel takes

    @Test("A press, a move or a release that was made for something older is refused. A drag goes on",
          arguments: Misfit.allCases, DragPart.allCases)
    private func misfit(_ misfit: Misfit, part: DragPart) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer)
        let step = try part.step(in: session), events = pointer.events
        let request = PointerDragRequest(
            session: session.token, generations: misfit.generations(request: 2), operation: step)
        #expect(try session.send(request).first().outcome
            == .rejected(misfit == .noNumber ? .invalidRequest : .staleLease))
        #expect(pointer.events == events && session.kernel.hasOpenMode())
    }

    /// Clicks and drags count together, so that a late request is recognized.
    @Test("Each step of a drag needs a higher number than the last one, and so does the next click")
    func numbers() throws {
        let session = try KernelSession(output: FakePointer()), owner = try session.pickUp()
        let late = PointerDragRequest(
            session: session.token, generations: pointerGenerations(request: 1), operation: .release(owner: owner))
        #expect(try session.send(late).first().outcome == .rejected(.invalidRequest))
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(!session.kernel.armPointerEffect(PointerEffectRequest(
            effectID: "click", session: session.token, generations: pointerGenerations(request: 2), plan: .click())))
    }

    @Test("A drag needs Free Mode, or the drag key", arguments: [false, true])
    func needsAMode(endedBefore: Bool) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: endedBefore)
        if endedBefore { session.kernel.forceFailOpen() }
        #expect(try session.drag(.begin(button: .primary)).outcome == .rejected(.invalidRequest))
        #expect(pointer.events.isEmpty)
    }

    @Test("No drag begins at a point that is not a number")
    func beginNowhere() throws {
        let pointer = FakePointer(), session = try KernelSession(output: pointer)
        let press = PointerDragOperation.begin(button: .primary, place: DesktopPoint(x: 1, y: .infinity))
        #expect(try session.drag(press).outcome == .rejected(.invalidRequest))
        #expect(pointer.events.isEmpty)
    }

    @Test("With Pointer Actions off, no drag begins")
    func needsAnOutput() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer)
        pointer.isOpen = false
        #expect(try session.drag(.begin(button: .primary)).outcome == .failedAndCleaned)
        #expect(pointer.events.isEmpty)
    }

    @Test("A drag begins only once the last move of the pointer has ended, also in the next session")
    func afterTheLastMove() throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        pointer.beforeFinish.once { pause.stop() }
        let move = try session.start(
            session.request(.moveOnly(target: .somewhere), completionPolicy: .continueFreeModeSession))
        #expect(pause.waitUntilReached())
        kernel.forceFailOpen()
        kernel.drainPointerCleanupForTests()
        try session.reopen()
        let press = session.send(session.request(.begin(button: .primary)))
        #expect(press.values.isEmpty && pointer.heldButtons.isEmpty)
        pause.resume()
        #expect(try move.first().isComplete && press.first().outcome.heldOwner != nil)
        #expect(pointer.primitives == [.move(to: .somewhere), .buttonDown(.primary)])
    }

    @Test("A drag does not begin while a click is about to start")
    func beforeAClick() throws {
        let session = try KernelSession(output: FakePointer())
        #expect(session.kernel.armPointerEffect(session.request(.click())))
        #expect(try session.drag(.begin(button: .primary)).outcome == .rejected(.invalidRequest))
    }

    @Test("A drag does one step at a time", arguments: [false, true])
    func oneAtATime(outputHasTheStep: Bool) throws {
        let stage = KernelStage(), pause = PausePoint()
        let session = try stage.openSession(freeMode: true), owner = try session.pickUp()
        if outputHasTheStep {
            stage.pointer.once(.preparing) { pause.stop() }
        } else {
            stage.duringSecureTypingRead.once { pause.stop() }
        }
        let move = session.send(session.request(.move(owner: owner, target: .somewhere)))
        #expect(pause.waitUntilReached())
        #expect(try session.drag(.release(owner: owner)).outcome == .rejected(.invalidRequest))
        pause.resume()
        #expect(try move.first().outcome == .moved(owner))
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    }

    @Test("The same step again is refused, and nothing is posted twice")
    func sameStep() throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer)
        let press = session.request(.begin(button: .primary))
        pointer.once(.posted) { pause.stop() }
        let answer = session.send(press)
        #expect(pause.waitUntilReached())
        #expect(try session.send(press).first().outcome == .rejected(.invalidRequest))
        pause.resume()
        #expect(try answer.first().outcome.heldOwner != nil)
        #expect(try session.send(press).first().outcome == .rejected(.invalidRequest))
        #expect(pointer.primitives == [.buttonDown(.primary)])
    }

    @Test("A refused step stays refused, also when it would be possible later")
    func refusedStep() throws {
        let session = try KernelSession(output: FakePointer()), owner = try session.pickUp()
        let refused = session.request(.begin(button: .secondary))
        #expect(try session.send(refused).first().outcome == .rejected(.invalidRequest))
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(try session.send(refused).first().outcome == .rejected(.invalidRequest))
    }

    // MARK: When something goes wrong on the way

    @Test("If the event of a step is lost or nothing confirms it, the drag ends, and the button goes up",
          arguments: DragPart.allCases, [false, true])
    private func failure(part: DragPart, wasPosted: Bool) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), step = try part.step(in: session)
        pointer.decide { $0.isCleanup ? .arrives : wasPosted ? .isUnconfirmed(arrived: true) : .isRefused }
        #expect(try session.drag(step).outcome == .failedAndCleaned)
        #expect(pointer.heldButtons.isEmpty && !session.kernel.hasOpenMode())
        #expect(pointer.primitives.filter(\.isRelease).count == pointer.primitives.filter(\.isPress).count)
    }

    @Test("If the session ends while the press is on its way, the button goes up again",
          arguments: [FakePointer.Moment.posted, .submitted])
    func endsDuringThePress(moment: FakePointer.Moment) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        pointer.once(moment) { kernel.forceFailOpen() }
        #expect(try session.drag(.begin(button: .primary)).outcome == .failedAndCleaned)
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }

    /// The button can even come up before the kernel hears that macOS has a move.
    @Test("If the button is up again before the output has answered, the late answer changes nothing", arguments: [
        (.press, .submitted), (.move, .posted), (.move, .submitted),
    ] as [(DragPart, FakePointer.Moment)])
    private func lateAnswer(part: DragPart, moment: FakePointer.Moment) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel, step = try part.step(in: session)
        pointer.once(moment) {
            kernel.forceFailOpen()
            kernel.drainPointerCleanupForTests()
        }
        #expect(try session.drag(step).outcome == .failedAndCleaned)
        #expect(kernel.pointerReleaseDebtIsSettled && pointer.needlessCleanups == 0)
        #expect(pointer.primitives.filter { !$0.isMove } == [.buttonDown(.primary), .buttonUp(.primary)])
        try session.reopen()
        let owner = try session.pickUp()
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    }

    @Test("A release that is on its way when the session ends is not posted twice, and a new start waits for it",
          arguments: [FakePointer.Moment.preparing, .checked, .posted, .submitted])
    func oneRelease(moment: FakePointer.Moment) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel, owner = try session.pickUp()
        pointer.once(moment, of: \.primitive.isRelease) {
            kernel.forceFailOpen()
            kernel.drainPointerCleanupForTests()
            #expect(kernel.recoverRuntimeHeartbeatAfterExplicitRestart() == (moment == .preparing))
        }
        #expect(try session.drag(.release(owner: owner)).outcome == .failedAndCleaned)
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
        #expect(kernel.pointerReleaseDebtIsSettled)
    }

    @Test("If a step fails while its button is coming up, the runtime hears of that when the button is up")
    func releaseOnItsWay() throws {
        let pointer = FakePointer(), pause = PausePoint(), confirmations = Collector<Bool>()
        let session = try KernelSession(output: pointer), kernel = session.kernel, owner = try session.pickUp()
        kernel.setPointerReleaseConfirmationObserver { confirmations.append(true) }
        pointer.once(.posted, of: \.isCleanup) { pause.stop() }
        pointer.once(.preparing) {
            kernel.forceFailOpen()
            #expect(pause.waitUntilReached())
        }
        let move = session.send(session.request(.move(owner: owner, target: .somewhere)))
        kernel.waitForTheOutput()
        kernel.drainPointerAcknowledgementsForTests()
        #expect(move.values.isEmpty && confirmations.values.isEmpty && !kernel.pointerReleaseDebtIsSettled)
        #expect(throws: SessionRefused.self) { try session.reopen() }

        pause.resume()
        #expect(try move.first().outcome == .failedAndCleaned)
        #expect(kernel.pointerReleaseDebtIsSettled && confirmations.values.count == 1)
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
        try session.reopen()
        _ = try session.pickUp()
    }

    // MARK: The end of a drag

    @Test("However the session ends, its drag ends too, and the button goes up once",
          arguments: SessionEnding.allCases)
    func sessionEnds(_ ending: SessionEnding) throws {
        let stage = KernelStage(), kernel = stage.kernel
        let session = try stage.openSession(freeMode: true)
        _ = try session.pickUp()
        ending.happen(on: stage)
        // Two of them change nothing by themselves. The app looks for them all the time.
        if ending == .noPermission { kernel.permissionDidRefresh() }
        if ending == .silentRuntime { #expect(kernel.runtimeHeartbeatWatchdogTick() == .tripped) }
        kernel.drainPointerCleanupForTests()
        #expect(!kernel.hasOpenMode() && stage.pointer.heldButtons.isEmpty)
        #expect(session.allButtonsAreUp(), "The runtime can ask for that")
        #expect(stage.pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }

    @Test("When the person moves the mouse while an item moves, the drag ends, and the runtime hears of it once")
    func mouseIsMoved() throws {
        let pointer = FakePointer(), owners = Collector<PointerDragOwner>()
        let session = try KernelSession(output: pointer), owner = try session.pickUp()
        session.kernel.setMouseTakeoverObserver { owners.append($0) }
        #expect(try session.drag(.move(owner: owner, target: .somewhere)).outcome == .moved(owner))
        for _ in 1...3 { session.kernel.mouseWasMoved() }
        session.kernel.drainPointerCleanupForTests()
        session.kernel.mouseWasMoved()
        session.kernel.pointerAcknowledgementQueue.sync {}
        #expect(pointer.heldButtons.isEmpty)
        #expect(owners.values == [owner])
        #expect(session.allButtonsAreUp())
        #expect(pointer.primitives == [.buttonDown(.primary), .move(to: .somewhere), .buttonUp(.primary)])
        #expect(!session.kernel.hasOpenMode())
    }

    /// A trackball can still roll while a button key is tapped or held.
    @Test("Until Arpino moves the item, and from the moment that it lets go, the person can move the mouse",
          arguments: [true, false])
    func mouseIsMovedAroundTheMoves(itemMoves: Bool) throws {
        let pointer = FakePointer(), owners = Collector<PointerDragOwner>()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        kernel.setMouseTakeoverObserver { owners.append($0) }
        pointer.once(.submitted) { kernel.mouseWasMoved() }
        let owner = try session.pickUp()
        kernel.mouseWasMoved()
        if itemMoves {
            #expect(try session.drag(.move(owner: owner, target: .somewhere)).outcome == .moved(owner))
        }
        pointer.once(.preparing) { kernel.mouseWasMoved() }
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        kernel.mouseWasMoved()
        kernel.pointerAcknowledgementQueue.sync {}
        #expect(owners.values.isEmpty && kernel.hasOpenMode() && session.allButtonsAreUp())
        #expect(pointer.primitives.count == (itemMoves ? 3 : 2))
    }

    @Test("If the person moves the mouse during a step, the button comes up at once. A new mode waits for the step")
    func mouseIsMovedDuringAStep() throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer), owner = try session.pickUp()
        pointer.once(.preparing) { pause.stop() }
        let move = session.send(session.request(.move(owner: owner, target: .somewhere)))
        #expect(pause.waitUntilReached())
        session.kernel.mouseWasMoved()
        #expect(session.allButtonsAreUp())
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
        #expect(throws: SessionRefused.self) { try session.reopen() }
        pause.resume()
        #expect(try move.first().outcome == .failedAndCleaned)
        try session.reopen()
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }

    @Test("The platform hears when an item begins to move, and when its drag is over")
    func beginAndEnd() throws {
        let pointer = FakePointer(), changes = Locked<[Bool]>([])
        let session = try KernelSession(output: pointer), kernel = session.kernel
        kernel.setDragObserver { changes.append($0) }
        let click = try session.pickUp()
        #expect(try session.drag(.release(owner: click)).outcome == .released(click))
        #expect(changes.value.isEmpty, "Nothing moves during a click")

        let first = try session.pickUp()
        for _ in 1...2 {
            #expect(try session.drag(.move(owner: first, target: .somewhere)).outcome == .moved(first))
            #expect(changes.value == [true])
        }
        #expect(try session.drag(.release(owner: first)).outcome == .released(first))
        #expect(changes.value == [true, false])

        let second = try session.pickUp()
        #expect(try session.drag(.move(owner: second, target: .somewhere)).outcome == .moved(second))
        kernel.mouseWasMoved()
        #expect(changes.value == [true, false, true, false])
    }

    /// Its repeats and its release then stay with Arpino too.
    @Test("Escape ends a drag at once, even while its button cannot be released")
    func escape() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        _ = try session.pickUp()
        pointer.decide { _ in .isRefused }
        #expect(kernel.press("Escape") == .consume(.cancel))
        #expect(!session.allButtonsAreUp())
        #expect(kernel.keepHolding("Escape") == .consume() && kernel.release("Escape") == .consume())
        #expect(!kernel.hasOpenMode())

        pointer.decide { _ in .arrives }
        // Now the app in front gets Escape as well, but the kernel tries again.
        kernel.tap("Escape")
        #expect(session.allButtonsAreUp())
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }

    @Test("An Escape that was down before the drag stays with the app in front, and the drag goes on")
    func escapeFromBefore() throws {
        let kernel = KernelStage().kernel
        kernel.press("Escape")
        let session = try KernelSession(kernel: kernel, keyMap: .testing()), owner = try session.pickUp()
        #expect(kernel.keepHolding("Escape") == .passThrough && kernel.release("Escape") == .passThrough)
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    }
}

// MARK: - Helpers

/// A step that does not belong to the drag that is going on.
private enum Intruder: CaseIterable, Sendable {
    case secondPress, moveOfAnotherDrag, releaseOfAnotherDrag
    /// The kernel takes no point that is not a number.
    case moveToNowhere

    func step(next owner: PointerDragOwner) -> PointerDragOperation {
        let other = PointerDragOwner(session: owner.session, button: owner.button, generations: owner.generations)
        return switch self {
        case .secondPress: .begin(button: .secondary)
        case .moveOfAnotherDrag: .move(owner: other, target: .somewhere)
        case .releaseOfAnotherDrag: .release(owner: other)
        case .moveToNowhere: .move(owner: owner, target: DesktopPoint(x: .nan, y: 2))
        }
    }
}
