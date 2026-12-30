import Testing
@testable import ArpinoCore

/// Every step of a drag takes time: the output asks macOS several things before it posts an event. So the kernel looks
/// again right before the event whether the step is still wanted.
@Suite("The last check before each step of a drag")
struct KernelDragCheckTests {
    // MARK: The last check before each step

    @Test("A step stops as soon as something speaks against it, and the button goes up",
          arguments: Change.all, DragPart.allCases)
    private func change(_ change: Change, before part: DragPart) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        let step = try part.step(in: session), runtimeAgrees = Locked(true)
        stage.pointer.once(.preparing) {
            switch change {
            case .runtimeSaysNo: runtimeAgrees.value = false
            case .sessionEnds(let ending): ending.happen(on: stage)
            }
        }
        #expect(try session.drag(step, isWanted: { runtimeAgrees.value }).outcome == .failedAndCleaned)
        #expect(stage.pointer.primitives == (part == .press ? [] : [.buttonDown(.primary), .buttonUp(.primary)]))
        // No other mode opens as long as a button is down.
        #expect(stage.kernel.hasOpenMode() == (part == .press && change.opensAMode))
    }

    @Test("Secure typing stops the press and the moves of a drag, but not its release",
          arguments: DragPart.allCases, SecureTyping.allCases)
    private func secureTyping(part: DragPart, begins: SecureTyping) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        let step = try part.step(in: session), isOn = stage.secureTypingIsOn
        if begins == .before { isOn.value = true }
        if begins == .whilePreparing { stage.pointer.once(.preparing) { isOn.value = true } }
        let answer = try session.drag(step, look: {
            if begins == .duringTheLook { isOn.value = true }
            return true
        })
        #expect((answer.outcome == .failedAndCleaned) == (part != .release))
        #expect(stage.pointer.moves.isEmpty && stage.pointer.heldButtons.isEmpty)
        #expect(stage.pointer.events.contains(where: \.isCleanup) == (part == .move))
    }

    @Test("If a step finds that the permission is gone or that the runtime is silent, the drag ends or never begins",
          arguments: [SessionEnding.noPermission, .silentRuntime], DragPart.allCases)
    private func foundByAStep(_ ending: SessionEnding, part: DragPart) throws {
        let stage = KernelStage(), session = try stage.openSession(freeMode: true)
        let step = try part.step(in: session)
        ending.happen(on: stage)
        #expect(try session.drag(step).outcome == .rejected(.staleLease))
        stage.kernel.drainPointerCleanupForTests()
        #expect(stage.pointer.primitives == (part == .press ? [] : [.buttonDown(.primary), .buttonUp(.primary)]))
    }

    /// If the drag must end, the runtime ends its session.
    @Test("Once macOS has a step, the kernel no longer asks the runtime about it", arguments: DragPart.allCases)
    private func changeAfterTheEvent(part: DragPart) throws {
        let pointer = FakePointer(), runtimeAgrees = Locked(true)
        let session = try KernelSession(output: pointer), step = try part.step(in: session)
        pointer.once(.posted) { runtimeAgrees.value = false }
        let answer = try session.drag(step, isWanted: { runtimeAgrees.value })
        #expect(answer.outcome != .failedAndCleaned && session.kernel.hasOpenMode())
        #expect(pointer.heldButtons == (part == .release ? [] : [.primary]))
    }

    // MARK: Keys that come before the button is down

    @Test("Without its key, the button does not go down", arguments: [false, true])
    func keyIsUp(before: Bool) throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel
        let press = try #require(kernel.press("Space").heldPress)
        let keys = try session.keys(owner: .buttonKey(press, mayBeUp: false))
        if before { kernel.release("Space") } else { pointer.once(.preparing) { kernel.release("Space") } }
        let answer = try session.drag(.begin(button: .primary), held: keys)
        #expect(answer.outcome == .failedAndCleaned && pointer.events.isEmpty)
    }

    @Test("If only a read says that the key is up, the press can be asked for again when the release has come",
          arguments: [true, false])
    func releaseAfterTheLastCheck(isInTime: Bool) throws {
        let pointer = FakePointer(), clock = Locked<UInt64>(1_000_000), keyIsDown = Locked(true)
        let session = try KernelSession(output: pointer, clock: clock), kernel = session.kernel
        kernel.setKeyStateProbe { _ in keyIsDown.value }
        let press = HeldOwnerQuery.buttonKey(try #require(kernel.press("Space").heldPress), mayBeUp: true)
        let keys = try session.keys(owner: press)
        keyIsDown.value = false
        guard case .withheld = try session.drag(.begin(button: .primary), held: keys).outcome
        else { throw SessionRefused() }
        // Until then, no press can depend on the key.
        #expect(throws: SessionRefused.self) { try session.keys(owner: press) }

        clock.value += SafetyKernel.ownerReleaseGraceNanoseconds - (isInTime ? 1 : 0)
        kernel.release("Space")
        #expect(kernel.hasOpenMode() == isInTime && pointer.events.isEmpty)
        if isInTime {
            let owner = try #require(try session.drag(.begin(button: .primary), held: session.keys(owner: press))
                .outcome.heldOwner)
            #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
            #expect(pointer.primitives == .click())
        }
    }

    // MARK: Moves that their keys refuse

    @Test("A move is left out if its keys have changed. The drag goes on", arguments: KeyChange.allCases)
    private func changedKeys(_ change: KeyChange) throws {
        let pointer = FakePointer(), wIsDown = Locked(true)
        let session = try KernelSession(output: pointer), kernel = session.kernel, owner = try session.pickUp()
        kernel.setKeyStateProbe { $0 != "W" || wIsDown.value }
        kernel.press("W")
        let keys = try session.keys(moving: [.up])
        switch change {
        case .released: kernel.release("W")
        case .releasedLate: pointer.once(.preparing) { kernel.release("W") }
        case .secondDirectionLate: pointer.once(.preparing) { kernel.press("D") }
        case .hiddenRelease: wIsDown.value = false
        }
        let answer = try session.drag(.move(owner: owner, target: .somewhere), held: keys)
        #expect(answer.outcome == .withheld(owner))
        #expect(pointer.primitives == [.buttonDown(.primary)])
        #expect(try session.drag(.move(owner: owner, target: .somewhere)).outcome == .moved(owner))
    }

    @Test("If macOS refuses a move, the drag ends")
    func refusedMove() throws {
        let pointer = FakePointer()
        let session = try KernelSession(output: pointer), kernel = session.kernel, owner = try session.pickUp()
        kernel.press("W")
        let keys = try session.keys(moving: [.up])
        pointer.decide { $0.isCleanup ? .arrives : .isRefused }
        let answer = try session.drag(.move(owner: owner, target: .somewhere), held: keys)
        #expect(answer.outcome == .failedAndCleaned)
        #expect(pointer.primitives == [.buttonDown(.primary), .buttonUp(.primary)])
    }
}

// MARK: - Helpers

/// What can speak against a step that is on its way.
private enum Change: Sendable {
    /// For example because the overlay has changed.
    case runtimeSaysNo
    case sessionEnds(SessionEnding)

    static let all = [Change.runtimeSaysNo] + SessionEnding.allCases.map(Change.sessionEnds)

    var opensAMode: Bool { if case .sessionEnds(let ending) = self { ending.opensAMode } else { false } }
}

/// When secure typing begins. The look at the target can wait for an app, so that is the longest part of the check.
private enum SecureTyping: CaseIterable, Sendable { case before, whilePreparing, duringTheLook }

/// What can happen to W after the runtime has prepared a move for it.
private enum KeyChange: CaseIterable, Sendable {
    /// Before the output gets the move, or while the output prepares it.
    case released, releasedLate
    case secondDirectionLate
    /// macOS says that the key is up, but no event has said so.
    case hiddenRelease
}

private extension KernelSession {
    /// Names the held keys that a step depends on, as the runtime does.
    func keys(
        owner: HeldOwnerQuery? = nil, moving directions: Set<Direction> = []
    ) throws -> RuntimeHeldInputAuthorization {
        guard case .authorized(let keys) = kernel.heldInputAuthorization(
            for: token, owner: owner, motion: HeldContributions(directions: directions)) else { throw SessionRefused() }
        return keys
    }
}
