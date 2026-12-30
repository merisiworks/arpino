import Testing
@testable import ArpinoCore

/// The runtime asks for each click, move and scroll with a request. The kernel posts it at most once and answers each
/// call once. A new request that does not fit the open session closes the mode, because then the two do not agree about
/// what is open. An old request changes nothing.
@Suite("Each request gets one answer")
struct PointerRequestTests {
    // MARK: A request must fit what is open

    @Test("A request that was made for something older or that has no number is refused, and the mode closes",
          arguments: Misfit.allCases)
    func misfit(_ misfit: Misfit) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        let request = PointerEffectRequest(
            effectID: "misfit", session: session.token, generations: misfit.generations(request: 1), plan: .click())
        #expect(!session.kernel.armPointerEffect(request))
        #expect(!session.kernel.hasOpenMode())

        // Also if the runtime starts it all the same.
        #expect(try session.kernel.startPointerEffect(request).first() == .refused(request, .staleLease))
        #expect(pointer.events.isEmpty)
    }

    @Test("A request of an earlier session is refused, and the open mode stays as it is")
    func earlierSession() throws {
        let session = try KernelSession(output: FakePointer(), freeMode: false)
        let request = session.request(.click())
        session.kernel.forceFailOpen()
        try session.reopen()
        #expect(!session.kernel.armPointerEffect(request))
        #expect(try session.kernel.startPointerEffect(request).first() == .refused(request, .staleLease))
        #expect(session.kernel.hasOpenMode())
    }

    @Test("Each request of a session needs a higher number than the last one", arguments: [
        (UInt64(1), false), (2, false), (3, true), (.max, true),
    ])
    func numbers(next: UInt64, isTaken: Bool) throws {
        let session = try KernelSession(output: FakePointer(), freeMode: true)
        let move = PointerEffectPlan.moveOnly(target: .somewhere)
        for _ in 1...2 { #expect(try session.perform(move, completionPolicy: .continueFreeModeSession).isComplete) }
        #expect(session.kernel.armPointerEffect(PointerEffectRequest(
            effectID: "next", session: session.token, generations: pointerGenerations(request: next), plan: move,
            completionPolicy: .continueFreeModeSession)) == isTaken)
    }

    @Test("While a request is not finished, the session takes no other one", arguments: [false, true])
    func oneAtATime(hasStarted: Bool) throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer, freeMode: false)
        let first = session.request(.click())
        #expect(session.kernel.armPointerEffect(first))
        if hasStarted {
            pointer.beforeBegin.once { pause.stop() }
            _ = session.kernel.startPointerEffect(first)
            #expect(pause.waitUntilReached())
        }
        #expect(!session.kernel.armPointerEffect(session.request(.click())))
        pause.resume()
        session.kernel.drainPointerOutputForTests()
        #expect(!session.kernel.hasOpenMode() && pointer.events.isEmpty)
    }

    // MARK: A session that ends on the way

    @Test("If the session ends before a request starts, the request is refused", arguments: SessionEnding.allCases)
    func endsBeforeTheStart(_ ending: SessionEnding) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        let request = session.request(.moveOnly(target: .somewhere), completionPolicy: .continueFreeModeSession)
        #expect(stage.kernel.armPointerEffect(request))
        ending.happen(on: stage)
        let reason: PointerEffectRejection = ending == .noPermission ? .capabilityUnavailable : .staleLease
        #expect(try stage.kernel.startPointerEffect(request).first() == .refused(request, reason))
        #expect(stage.pointer.events.isEmpty && stage.kernel.hasOpenMode() == ending.opensAMode)
    }

    @Test("If the session ends while a move is on its way, the mode does not stay open",
          arguments: SessionEnding.allCases, MoveMoment.allCases)
    private func endsOnTheWay(_ ending: SessionEnding, moment: MoveMoment) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        moment.once(on: stage.pointer) { ending.happen(on: stage) }
        let request = session.request(.moveOnly(target: .somewhere), completionPolicy: .continueFreeModeSession)
        let answer = try session.start(request).first()
        switch moment {
        case .beforeTheEvent: #expect(answer == .refused(request, .staleLease))
        // The kernel does not ask for the permission again after the last event, but the next key does.
        case .afterTheEvent where ending == .noPermission: #expect(answer.isComplete)
        case .afterTheEvent: #expect(answer == .failed(request))
        // The kernel has already judged how the move ended.
        case .beforeTheFinish: #expect(answer.isComplete)
        }
        #expect(stage.pointer.events.count == (moment == .beforeTheEvent ? 0 : 1))
        // If no step finds that the runtime is silent, the watchdog does.
        stage.kernel.runtimeHeartbeatWatchdogTick()
        #expect(stage.kernel.hasOpenMode() == ending.opensAMode)
    }

    @Test("A request that waits for an earlier one posts nothing once its session has ended")
    func endsWhileItWaits() throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer, freeMode: true)
        pointer.beforeFinish.once { pause.stop() }
        let first = try session.start(session.request(.moveOnly(target: .somewhere)))
        #expect(pause.waitUntilReached())
        try session.reopen()
        let waiting = session.request(.click()), answer = try session.start(waiting)
        session.kernel.forceFailOpen()
        pause.resume()
        #expect(try first.first().isComplete)
        #expect(try answer.first() == .refused(waiting, .staleLease))
        #expect(pointer.events.count == 1)
    }

    @Test("A request that ends late does not touch the next session", arguments: MoveMoment.allCases)
    private func lateEnd(moment: MoveMoment) throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer, freeMode: true)
        moment.once(on: pointer) { pause.stop() }
        let old = try session.start(
            session.request(.moveOnly(target: .somewhere), completionPolicy: .continueFreeModeSession))
        #expect(pause.waitUntilReached())
        session.kernel.forceFailOpen()
        try session.reopen()
        let new = try session.start(session.request(.click()))
        pause.resume()
        #expect(try old.first().isComplete == (moment == .beforeTheFinish))
        #expect(try new.first().isComplete)
    }

    // MARK: Another call

    @Test("The same request again is refused, and nothing is posted twice")
    func sameRequest() throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer, freeMode: false), kernel = session.kernel
        let request = session.request(.click())
        pointer.once(.posted, of: \.primitive.isPress) { pause.stop() }
        let answer = try session.start(request)
        #expect(pause.waitUntilReached())
        #expect(try kernel.startPointerEffect(request).first() == .refused(request, .staleLease))
        pause.resume()
        #expect(try answer.first().isComplete)
        #expect(try kernel.startPointerEffect(request).first() == .refused(request, .staleLease))
        #expect(pointer.primitives == request.plan.primitives)
    }

    @Test("The kernel posts only what it has agreed to")
    func anotherPlan() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        let agreed = session.request(.click(button: .middle)), other = agreed.with(.click())
        #expect(session.kernel.armPointerEffect(agreed))
        #expect(try session.kernel.startPointerEffect(other).first() == .refused(other, .staleLease))
        #expect(try session.kernel.startPointerEffect(agreed).first().isComplete)
        #expect(pointer.primitives == agreed.plan.primitives)
    }

    // MARK: When the answer comes

    @Test("The answer comes after the output has finished")
    func afterTheFinish() throws {
        let pointer = FakePointer(), pause = PausePoint()
        let session = try KernelSession(output: pointer, freeMode: false)
        pointer.beforeFinish.once { pause.stop() }
        let request = session.request(.click())
        let answer = try session.start(request)
        #expect(pause.waitUntilReached())
        session.kernel.drainPointerAcknowledgementsForTests()
        #expect(answer.values.isEmpty && pointer.primitives == request.plan.primitives)
        pause.resume()
        #expect(try answer.first().isComplete)
    }

    @Test("The output hears once that a request is over, also if the session ends at that moment",
          arguments: [PointerEffectCompletionPolicy.continueFreeModeSession, .endSession])
    func oneFinish(policy: PointerEffectCompletionPolicy) throws {
        let pointer = FakePointer(), secondTime = Collector<Bool>()
        let session = try KernelSession(output: pointer, freeMode: true), kernel = session.kernel
        pointer.beforeFinish.once {
            pointer.beforeFinish.once { secondTime.append(true) }
            kernel.forceFailOpen()
            kernel.drainPointerCleanupForTests()
        }
        _ = try session.start(session.request(.moveOnly(target: .somewhere), completionPolicy: policy)).first()
        kernel.waitForTheOutput()
        #expect(secondTime.values.isEmpty)
        pointer.beforeFinish.clear()
    }

    @Test("Before the runtime hears of a refusal, the keys go to the app in front again, and Arpino can quit")
    func refusedBeforeTheAnswer() throws {
        let stage = KernelStage(), session = try stage.openSession(), kernel = stage.kernel
        stage.pointer.isOpen = false
        let resume = kernel.holdPointerAcknowledgementsForTests()
        let request = session.request(.click())
        let answer = try session.start(request)
        kernel.waitForTheOutput()
        #expect(!kernel.hasOpenMode())
        #expect(try kernel.shutDown() == .safeToTerminate)
        #expect(answer.values.isEmpty)
        resume()
        #expect(try answer.first() == .refused(request, .capabilityUnavailable))
    }
}

// MARK: - Helpers

/// Where a move is when something happens.
private enum MoveMoment: CaseIterable, Sendable {
    /// The output still asks macOS several things.
    case beforeTheEvent
    /// macOS has the event.
    case afterTheEvent
    /// The output has not finished the request.
    case beforeTheFinish

    func once(on pointer: FakePointer, _ action: @escaping @Sendable () -> Void) {
        switch self {
        case .beforeTheEvent: pointer.once(.preparing, action)
        case .afterTheEvent: pointer.once(.posted, action)
        case .beforeTheFinish: pointer.beforeFinish.once(action)
        }
    }
}

private extension PointerEffectRequest {
    /// The same name and the same numbers, with another plan.
    func with(_ plan: PointerEffectPlan) -> PointerEffectRequest {
        PointerEffectRequest(
            effectID: effectID, session: session, generations: generations, plan: plan,
            completionPolicy: completionPolicy)
    }
}
