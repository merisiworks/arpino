import Testing
@testable import ArpinoCore

/// Much can change between the key that asks for an event and the event itself. So the kernel asks everything again
/// right before each event. After a no, it posts nothing more, except the release of a button that is down.
@Suite("The last check before each event")
struct PointerCheckTests {
    // MARK: What must still be true

    @Test("A click stops as soon as something speaks against it, and its button does not stay down",
          arguments: Change.all, click.primitives)
    private func change(_ change: Change, before event: PointerEffectPrimitive) throws {
        let stage = KernelStage(), session = try stage.openSession()
        let runtime = RuntimeAnswers()
        stage.pointer.once(.preparing, of: { $0.primitive == event }) { change.happen(on: stage, runtime) }
        let request = session.request(click)
        let answer = try session.start(request, checks: runtime.checks).first()
        switch event {
        case .buttonUp:
            #expect(answer.isComplete == change.letsTheClickFinish)
            #expect(answer.isComplete || answer == .failed(request, presses: 1))
            #expect(stage.pointer.primitives == click.primitives && !stage.kernel.hasOpenMode())
        default:
            #expect(stage.pointer.primitives == (event.isPress ? [.move(to: .somewhere)] : []))
            // The runtime decides what follows from its own no. After any other one, the mode is closed.
            #expect(stage.kernel.hasOpenMode() == change.isTheRuntimes)
            if change.isTheRuntimes {
                #expect(answer.outcome == .withheld && answer.presses == 0)
            } else {
                #expect(answer == (event.isPress ? .failed(request) : .refused(request, .staleLease)))
            }
        }
    }

    /// For example when the click puts the cursor into a password field.
    @Test("If secure typing begins while the button of a click is down, the click is complete all the same")
    func secureTypingDuringAClick() throws {
        let stage = KernelStage(), session = try stage.openSession()
        stage.pointer.once(.submitted, of: \.primitive.isPress) { stage.secureTypingIsOn.value = true }
        #expect(try session.perform(click).isComplete)
        #expect(stage.pointer.primitives == click.primitives)
    }

    @Test("Without the permission of macOS, or with Pointer Actions off, nothing is posted",
          arguments: Need.allCases, [false, true])
    private func missing(_ need: Need, afterTheStart: Bool) throws {
        let stage = KernelStage(), session = try stage.openSession()
        let request = session.request(click)
        #expect(stage.kernel.armPointerEffect(request))
        if afterTheStart { stage.pointer.beforeBegin.once { need.goAway(on: stage) } } else { need.goAway(on: stage) }
        #expect(try stage.kernel.startPointerEffect(request).first() == .refused(request, .capabilityUnavailable))
        #expect(stage.pointer.events.isEmpty)
    }

    @Test("If Pointer Actions go off during a click, only the release of its button is still posted",
          arguments: click.primitives.dropLast())
    func pointerActionsGoOff(after event: PointerEffectPrimitive) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        pointer.once(.submitted, of: { $0.primitive == event }) { pointer.isOpen = false }
        let request = session.request(click)
        #expect(try session.start(request).first() == .failed(request, presses: event.isPress ? 1 : 0))
        #expect(pointer.primitives == (event.isPress ? click.primitives : [event]))
    }

    @Test("If the pointer output finds that the displays have changed, nothing is posted")
    func outputFindsAChange() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        pointer.displaysHaveChanged()
        let request = session.request(click)
        #expect(try session.start(request).first() == .refused(request, .staleLease))
        #expect(!session.kernel.hasOpenMode() && pointer.events.isEmpty)
    }

    @Test("The clock is read after everything that can take long")
    func clockAfterSlowReads() throws {
        let stage = KernelStage(), session = try stage.openSession()
        stage.duringSecureTypingRead.once { stage.letPass(.seconds(1)) }
        #expect(try !session.perform(click).isComplete)
        #expect(stage.pointer.events.isEmpty && stage.kernel.runtimeHeartbeatWatchdogIsTripped())
    }

    @Test("A slow answer about secure typing does not close a mode that has opened meanwhile")
    func lateSecureTyping() throws {
        let stage = KernelStage(), session = try stage.openSession()
        let request = session.request(click)
        stage.duringSecureTypingRead.once {
            stage.kernel.forceFailOpen()
            #expect(throws: Never.self) { try session.reopen() }
            stage.secureTypingIsOn.value = true
        }
        #expect(try session.start(request).first() == .refused(request, .staleLease))
        #expect(stage.kernel.hasOpenMode() && stage.pointer.events.isEmpty)
    }

    /// First comes a slow part that asks macOS and the app in front, then a quick one right before the event. The
    /// kernel does not rely on an output that asks for them in this order.
    @Test("Each part of the last check counts once, and the quick part only after the slow one", arguments: [
        ([CheckPart.slow, .quick], [true, true]),
        ([.quick], [false]),
        ([.slow, .slow], [true, false]),
        ([.slow, .quick, .quick], [true, true, false]),
        ([.slow, .quick, .slow], [true, true, false]),
        ([.slowSaysNo, .quick], [false, false]),
    ])
    private func twoParts(asked: [CheckPart], answers: [Bool]) {
        let admission = PointerPrimitiveSubmissionAdmission()
        let heard = asked.map { part in
            switch part {
            case .slow: admission.probe { true }
            case .slowSaysNo: admission.probe { false }
            case .quick: admission.check { true }
            }
        }
        #expect(heard == answers && admission.wasDenied == answers.contains(false))
    }

    // MARK: Escape

    @Test("Escape takes back every click of its session, also one that comes later. The next session clicks again")
    func escapeBeforeTheClick() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false)
        session.kernel.tap("Escape")
        #expect(!session.kernel.armPointerEffect(session.request(click)))
        try session.reopen()
        #expect(try session.perform(click).isComplete)
        #expect(pointer.primitives == click.primitives)
    }

    @Test("Escape during a double or triple click lets the click that has begun finish, and no other one begins",
          arguments: EscapeInAClick.all)
    private func escapeBetweenClicks(_ escape: EscapeInAClick) throws {
        let pointer = FakePointer(), decisions = Collector<KeyDecision>()
        let session = try KernelSession(output: pointer, freeMode: false), kernel = session.kernel
        pointer.once(escape.moment, of: nth(escape.click, escape.event)) { decisions.append(kernel.press("Escape")) }
        let plan = PointerEffectPlan.moveAndClick(target: .somewhere, count: escape.count)
        let answer = try session.perform(plan)
        #expect(!answer.isComplete)
        #expect(pointer.primitives == Array(plan.primitives.prefix(1 + 2 * escape.click)))

        #expect(try decisions.first() == .consume(.cancel) && kernel.release("Escape") == .consume())
    }

    // MARK: Steps that a key can take back

    @Test("The pointer's own way to a found control can be taken back until macOS has it. The grid stays open",
          arguments: [false, true])
    func takenBack(tooLate: Bool) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: false), kernel = session.kernel
        kernel.press("A")
        let release = try #require(kernel.release("A").guidedMoveRelease)
        let request = session.request(
            .moveOnly(target: .somewhere), completionPolicy: .continueGuidedSelection(release))
        pointer.once(tooLate ? .posted : .preparing) { kernel.press("PageDown") }
        #expect(try session.start(request).first().outcome == (tooLate ? .committed : .withheld))
        #expect(pointer.events.count == (tooLate ? 1 : 0) && kernel.hasOpenMode())
    }

    @Test("If the session ends while a key takes a step back, Free Mode does not go on",
          arguments: SessionEnding.allCases.filter { $0 != .noPermission })
    func takenBackAtTheEnd(ending: SessionEnding) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        let (request, checks) = try HeldStep.move.prepare(in: session)
        stage.pointer.once(.preparing) {
            stage.kernel.release("D")
            ending.happen(on: stage)
        }
        #expect(try session.start(request, checks: checks).first() == .refused(request, .staleLease))
        #expect(stage.kernel.hasOpenMode() == ending.opensAMode && stage.pointer.events.isEmpty)
    }

    /// A held key repeats its steps. Each step says for which keys it was made.
    @Test("A step is left out if the keys that it was made for have changed. Free Mode goes on",
          arguments: HeldStep.allCases, LaterKeys.allCases)
    private func changedKeys(_ step: HeldStep, _ later: LaterKeys) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: true), kernel = session.kernel
        let (request, checks) = try step.prepare(in: session)
        pointer.once(.preparing) { later.happen(on: kernel, during: step) }
        let answer = try session.start(request, checks: checks).first()
        #expect(answer.isComplete == step.doesNotMind.contains(later))
        #expect(pointer.primitives == (answer.isComplete ? request.plan.primitives : []))
        #expect(kernel.hasOpenMode())
    }

    /// Free Mode cannot scroll and click at once.
    @Test("A mouse-button key leaves a move alone. Next to a scroll key, it closes Free Mode",
          arguments: HeldStep.allCases)
    private func mouseButtonKey(_ step: HeldStep) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer, freeMode: true), kernel = session.kernel
        let (request, checks) = try step.prepare(in: session)
        pointer.once(.preparing) { kernel.press("Space") }
        #expect(try session.start(request, checks: checks).first().isComplete == (step == .move))
        #expect(kernel.hasOpenMode() == (step == .move) && pointer.events.count == (step == .move ? 1 : 0))
    }
}

// MARK: - Helpers

/// The click of most of these tests: a move, a press and a release.
private let click = PointerEffectPlan.moveAndClick(target: .somewhere)

/// What the runtime answers when the kernel asks it.
private struct RuntimeAnswers: Sendable {
    let overlayIsThere = Locked(true)
    /// The runtime asks another app for this, so it can take a while.
    let targetIsThere = Locked(true)

    var checks: RuntimeSubmissionChecks {
        RuntimeSubmissionChecks(probe: { _, _ in targetIsThere.value }, isCurrent: { overlayIsThere.value })
    }
}

/// What can speak against a click that is on its way.
private enum Change: Sendable {
    case overlayGone, targetGone, secureTyping
    case sessionEnds(SessionEnding)

    static let all: [Change] = [.overlayGone, .targetGone, .secureTyping] + [
        SessionEnding.escape, .keyRecording, .quit, .newSettings, .silentRuntime, .noPermission, .brokenKeyStream,
        .failOpen,
    ].map(Change.sessionEnds)

    /// After the press of its button, only the end of the session ends a click, and the kernel lets go of the button.
    var letsTheClickFinish: Bool { if case .sessionEnds = self { false } else { true } }

    /// The runtime has said no itself.
    var isTheRuntimes: Bool {
        switch self {
        case .overlayGone, .targetGone: true
        case .secureTyping, .sessionEnds: false
        }
    }

    func happen(on stage: KernelStage, _ runtime: RuntimeAnswers) {
        switch self {
        case .overlayGone: runtime.overlayIsThere.value = false
        case .targetGone: runtime.targetIsThere.value = false
        case .secureTyping: stage.secureTypingIsOn.value = true
        case .sessionEnds(let ending): ending.happen(on: stage)
        }
    }
}

private enum Need: CaseIterable, Sendable {
    case permission, pointerActions

    func goAway(on stage: KernelStage) {
        switch self {
        case .permission: stage.hasPermission.value = false
        case .pointerActions: stage.pointer.isOpen = false
        }
    }
}

private enum CheckPart { case slow, slowSaysNo, quick }

/// The person presses Escape during one of the clicks of a double or triple click.
private struct EscapeInAClick: Sendable, CustomTestStringConvertible {
    let count: PointerClickCount
    let click: Int
    /// The event of that click, and how far it is.
    let event: PointerEffectPrimitive
    let moment: FakePointer.Moment

    var testDescription: String { "click \(click) of \(count.rawValue), \(event), \(moment)" }

    static let all = [PointerClickCount.two, .three].flatMap { count in
        (1...count.rawValue).flatMap { click in
            [
                EscapeInAClick(count: count, click: click, event: .buttonDown(.primary), moment: .checked),
                EscapeInAClick(count: count, click: click, event: .buttonUp(.primary), moment: .preparing),
                EscapeInAClick(count: count, click: click, event: .buttonUp(.primary), moment: .submitted),
            ]
        }
    }
}

/// Fits only the nth of these events.
private func nth(_ number: Int, _ primitive: PointerEffectPrimitive) -> @Sendable (FakePointer.Event) -> Bool {
    let count = Locked(0)
    return { event in
        event.primitive == primitive && count.update { $0 += 1; return $0 } == number
    }
}

/// A step that Free Mode repeats while its key is held.
private enum HeldStep: CaseIterable, Sendable {
    /// D is held, which moves the pointer to the right.
    case move
    /// Comma is held, which scrolls down smoothly.
    case pixels
    /// The same press of Comma, which scrolls down line by line.
    case lines

    var key: String { self == .move ? "D" : "Comma" }

    var plan: PointerEffectPlan {
        switch self {
        case .move: .moveOnly(target: .somewhere)
        case .pixels: .scrollOnly(PointerPixelScrollDelta(horizontal: 0, vertical: -8))
        case .lines: .lineScrollOnly(PointerLineScrollDelta(horizontal: 0, vertical: -3))
        }
    }

    /// What may happen before the step without changing it.
    var doesNotMind: Set<LaterKeys> {
        switch self {
        case .move, .pixels: [.keyOfTheOtherKind, .keyForTheApp]
        // They belong to a press that has come already.
        case .lines: Set(LaterKeys.allCases)
        }
    }

    /// Presses the key, and prepares its step as the runtime does.
    func prepare(in session: KernelSession) throws -> (PointerEffectRequest, RuntimeSubmissionChecks) {
        let press = session.kernel.press(key)
        guard self != .lines else {
            return (
                session.request(plan, completionPolicy: .continueFreeModeSession, routedAt: press.routedAt), .init())
        }
        guard case .authorized(let keys) = session.kernel.heldInputAuthorization(
            for: session.token, owner: nil,
            motion: HeldContributions(directions: self == .move ? [.right] : [],
                                      scrollDirections: self == .move ? [] : [.down]))
        else { throw SessionRefused() }
        return (session.request(plan, completionPolicy: .continueFreeModeSession), .init(heldInput: keys))
    }
}

/// What the person does after a step was prepared.
private enum LaterKeys: CaseIterable, Sendable {
    /// With the key of the step.
    case letsGo, pressesAgain
    /// A second key that moves or scrolls, as the first one does.
    case otherDirection, thereAndBack
    case speed
    /// A scroll key during a move, or a key that moves during a scroll.
    case keyOfTheOtherKind
    case keyForTheApp

    func happen(on kernel: SafetyKernel, during step: HeldStep) {
        let secondKey = step == .move ? "W" : "Slash"
        switch self {
        case .letsGo: kernel.release(step.key)
        case .pressesAgain:
            kernel.release(step.key)
            kernel.press(step.key)
        case .otherDirection: kernel.press(secondKey)
        case .thereAndBack: kernel.tap(secondKey)
        case .speed: kernel.press("J")
        case .keyOfTheOtherKind: kernel.press(step == .move ? "Comma" : "W")
        case .keyForTheApp: kernel.press("P")
        }
    }
}
