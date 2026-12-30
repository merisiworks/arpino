import AppKit
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// What may change in the last moment before a step is posted: the person's mouse, a key, or what Arpino may do. And
// where the button goes down although the pointer has moved.

/// When the person moves the mouse while a drag step is on its way.
enum TakeoverMoment: CaseIterable, Sendable { case duringTheQuestion, duringTheLastChecks }

@Test("When the person moves the mouse, a move of the drag on its way is not posted, and the drag ends",
      arguments: TakeoverMoment.allCases)
func dragMoveIsNotPostedWhenThePersonMovesTheMouse(moment: TakeoverMoment) throws {
    let session = try DragSession(), ended = Collector<PointerDragOwner>()
    session.kernel.setMouseTakeoverObserver { ended.append($0) }
    let owner = try session.pickUp()
    session.movePhysicalMouse(moment)

    let answer = try session.drag(.move(owner: owner, target: nativePointerTarget))

    #expect(answer.outcome == .failedAndCleaned)
    #expect(try ended.first() == owner)
    #expect(session.allButtonsAreUp())
    #expect(session.mouse.types == [.leftMouseDown, .leftMouseUp])
    #expect(ended.values == [owner])
}

@Test("A press and a release on their way go on when the person moves the mouse", arguments: TakeoverMoment.allCases)
func clickGoesOnWhenThePersonMovesTheMouse(moment: TakeoverMoment) throws {
    let session = try DragSession()
    session.movePhysicalMouse(moment)
    let owner = try session.pickUp()
    session.movePhysicalMouse(moment)
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(session.mouse.types == [.leftMouseDown, .leftMouseUp] && session.allButtonsAreUp())
}

private extension DragSession {
    /// The pointer stays at its whole point. So it is the movement alone that can end a drag.
    func movePhysicalMouse(_ moment: TakeoverMoment) {
        let move: @Sendable () -> Void = { [unowned self] in movePhysicalMouse(to: nativePointerTarget) }
        switch moment {
        case .duringTheQuestion: mouse.duringQuestion.once(move)
        case .duringTheLastChecks: duringTheLastChecks(move)
        }
    }
}

// MARK: - While the kernel asks about protected typing

/// What can change while the kernel asks macOS, right before it posts a press or a move, whether a password is being
/// typed. The answer can take long.
enum ChangeDuringTheLastRead: CaseIterable, Sendable {
    case heartbeatIsLate
    /// The kernel may not post any more.
    case kernelPermission
    /// The output may not post any more.
    case capabilityGeneration
    /// The second press comes too late for a double click.
    case doubleClickInterval
    /// Another thread cancels. It must not have to wait for the answer.
    case cancellation
}

@Test("A click's press is not posted when something changes during the kernel's last look at protected typing",
      arguments: ChangeDuringTheLastRead.allCases)
func pressIsNotPostedAfterAChangeDuringTheLastRead(change: ChangeDuringTheLastRead) throws {
    let kernelClock = Locked<UInt64>(100)
    let hasPermission = Locked(true), cancelled = Locked(false)
    let authority = ClickAuthority()
    let mouse = FakeMouse(), lastRead = Hook()
    let isDoubleClick = change == .doubleClickInterval
    let click = try ArmedPointerEffect(
        output: pointerOutput(mouse, authority: { authority.output.value }, doubleClickInterval: { 0.5 }),
        plan: .moveAndClick(target: nativePointerTarget, count: isDoubleClick ? .two : .one),
        clock: kernelClock, hasPermission: { hasPermission.value })
    authority.kernel.value = click.kernel
    click.kernel.setProtectedInputProbe { lastRead.pass(); return false }
    // This question is about the press, or about the second one. The kernel's last read comes after it.
    mouse.duringQuestion.once(atPass: isDoubleClick ? 4 : 2) {
        lastRead.once {
            switch change {
            case .heartbeatIsLate: kernelClock.update { $0 += 3_600_000_000_000 }
            case .kernelPermission: hasPermission.value = false
            case .capabilityGeneration: authority.lose(.capabilityGeneration)
            case .doubleClickInterval: mouse.wait(milliseconds: 501)
            case .cancellation:
                cancelled.value = onAnotherThread { authority.lose(.session) }.waitForCount(1)
            }
        }
    }

    let answer = try click.perform()

    #expect(lastRead.runs == 1)
    #expect(mouse.types == (isDoubleClick ? clickEventTypes(1) : [.mouseMoved]))
    #expect(answer.outcome != .committed)
    click.kernel.drainPointerCleanupForTests()
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(cancelled.value == (change == .cancellation))
}

@Test("A drag's move is not posted when the person cancels or moves the mouse during the kernel's last look",
      arguments: [false, true])
func moveIsNotPostedAfterAChangeDuringTheLastRead(personMovesTheMouse: Bool) throws {
    let session = try DragSession()
    let kernel = session.kernel, lastRead = Hook()
    kernel.setProtectedInputProbe { lastRead.pass(); return false }
    let owner = try session.pickUp()
    let hasEnded = Locked(false)
    session.mouse.duringQuestion.once {
        lastRead.once {
            // Nobody has to wait for the answer.
            hasEnded.value = onAnotherThread {
                if personMovesTheMouse { kernel.mouseWasMoved() } else { kernel.forceFailOpen() }
            }.waitForCount(1)
        }
    }

    let answer = try session.drag(.move(owner: owner, target: DesktopPoint(x: 610, y: 460)))

    #expect(lastRead.runs == 1 && hasEnded.value)
    #expect(answer.outcome != .moved(owner))
    // The button is let go all the same.
    #expect(session.allButtonsAreUp())
    #expect(session.mouse.types == [.leftMouseDown, .leftMouseUp])
}

// MARK: - The held keys

private extension DragSession {
    /// Space holds the button and D moves the drag to the right, once.
    func startDragWithKeys() throws -> PointerDragOwner {
        key("Space")
        key("D")
        let owner = try pickUp(held: holding("Space", mayBeUp: true))
        #expect(try move(owner, to: DesktopPoint(x: 600, y: 450), by: .right).outcome == .moved(owner))
        return owner
    }

    /// A move that depends on Space and on the key of its direction.
    func move(_ owner: PointerDragOwner, to target: DesktopPoint,
              by direction: Direction) throws -> PointerDragAcknowledgement {
        try drag(.move(owner: owner, target: target),
                 held: holding("Space", mayBeUp: false, moving: [direction]))
    }
}

@Test("A drag move whose key was let go is not posted, and the drag goes on with the next key")
func dragGoesOnAfterAMoveWhoseKeyWasLetGo() throws {
    let session = try DragSession()
    let kernel = session.kernel, mouse = session.mouse
    let owner = try session.startDragWithKeys()

    // The next move is ready to be posted. D is up by then, but its event never arrives.
    mouse.duringQuestion.once { [unowned session] in session.releaseUnseen("D") }
    let withheld = try session.move(owner, to: DesktopPoint(x: 610, y: 450), by: .right)
    #expect(withheld.outcome == .withheld(owner))
    #expect(mouse.types == [.leftMouseDown, .leftMouseDragged])

    #expect(kernel.confirmHeldInput(for: session.token) == .confirmed)
    #expect(kernel.heldContributions(for: session.token)?.directions == [])
    session.key("W")
    #expect(try session.move(owner, to: DesktopPoint(x: 600, y: 440), by: .up).outcome == .moved(owner))
    session.key("W", .up)
    session.key("Space", .up)
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(mouse.types == [.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp])
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(kernel.heldContributions(for: session.token) != nil)
}

@Test("When the person moves the mouse around a move whose key was let go, the drag ends", arguments: [true, false])
func dragEndsWhenTheMouseMovesAroundAWithheldMove(duringTheStep: Bool) throws {
    let session = try DragSession()
    let owner = try session.startDragWithKeys()

    session.mouse.duringQuestion.once { [unowned session] in
        session.releaseUnseen("D")
        if duringTheStep { session.movePhysicalMouse() }
    }
    let move = try session.move(owner, to: DesktopPoint(x: 610, y: 450), by: .right)
    if !duringTheStep {
        #expect(move.outcome == .withheld(owner))
        session.movePhysicalMouse()
    }

    #expect(session.allButtonsAreUp())
    let next = try session.drag(.move(owner: owner, target: DesktopPoint(x: 610, y: 440)))
    #expect(next.outcome != .moved(owner))
    #expect(session.mouse.types == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
}

/// A click's press is about to be posted, and its key, Space, is up by then, but the event of that has not arrived.
/// This is what comes next.
enum ChangeBeforeThePress: CaseIterable, Sendable {
    /// The key-up arrives in time, so this is a real click.
    case keyUpInTime
    case keyUpTooLate
    /// Space is pressed again before its key-up arrives.
    case keyPressedAgain
    /// Escape ends the session.
    case sessionEnds
}

@Test("A click's press whose key is up already is posted only when the key-up arrives in time",
      arguments: ChangeBeforeThePress.allCases)
func pressWhoseKeyIsUpNeedsTheKeyUpInTime(change: ChangeBeforeThePress) throws {
    let start: UInt64 = 1_000_000
    let clock = Locked(start), hasChanged = Locked(false)
    let session = try DragSession(clock: clock)
    let kernel = session.kernel
    #expect(session.key("Space").intent == .freeModeButton(.primary, isHeld: true))
    let held = try session.holding("Space", mayBeUp: true)
    session.releaseUnseen("Space")
    // The kernel's own checks have passed here.
    session.duringTheLastChecks { [unowned session] in
        hasChanged.value = true
        switch change {
        case .keyUpInTime:
            clock.value = start + 10_000_000
            #expect(session.key("Space", .up).intent == .freeModeButton(.primary, isHeld: false))
        case .keyUpTooLate:
            clock.value = start + SafetyKernel.ownerReleaseGraceNanoseconds
            session.key("Space", .up)
        case .keyPressedAgain:
            #expect(session.key("Space").intent == .cancel)
        case .sessionEnds:
            kernel.forceFailOpen()
        }
    }

    let press = try session.drag(.begin(button: .primary), held: held)

    #expect(hasChanged.value)
    if change == .keyUpInTime {
        let owner = try #require(press.outcome.heldOwner)
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
        #expect(session.mouse.types == [.leftMouseDown, .leftMouseUp])
    } else {
        #expect(press.outcome.heldOwner == nil)
        kernel.drainPointerCleanupForTests()
        #expect(session.mouse.events.isEmpty)
    }
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
}

@Test("If the key-up comes only after the last check, the press is posted then")
func pressIsPostedAfterALateKeyUp() throws {
    let session = try DragSession()
    session.key("Space")
    let held = try session.holding("Space", mayBeUp: true)
    session.releaseUnseen("Space")
    guard case .withheld = try session.drag(.begin(button: .primary), held: held).outcome
    else { throw SessionRefused() }
    #expect(session.mouse.events.isEmpty && session.output.isAvailable)

    #expect(session.key("Space", .up).intent == .freeModeButton(.primary, isHeld: false))
    let owner = try session.pickUp(held: session.holding("Space", mayBeUp: true))
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(session.mouse.types == [.leftMouseDown, .leftMouseUp])
    #expect(session.kernel.pointerButtonCleanupLedgerIsEmpty)
}

@Test("After a press was posted, pressing its key again only lets the button go")
func postedPressIsReleasedWhenItsKeyIsPressedAgain() throws {
    let session = try DragSession()
    session.key("Space")
    _ = try session.pickUp(held: session.holding("Space", mayBeUp: true))
    // The key-up never arrives, so nobody knows how long the key was held.
    session.releaseUnseen("Space")
    #expect(session.key("Space").intent == .cancel)
    #expect(session.allButtonsAreUp())
    #expect(session.mouse.types == [.leftMouseDown, .leftMouseUp])
}

@Test("A drag move that the keys no longer ask for is not posted, and the drag goes on")
func moveThatOtherKeysReplaceIsWithheld() throws {
    let session = try DragSession()
    let mouse = session.mouse
    let owner = try session.startDragWithKeys()
    // With W, the keys ask for a move up and to the right, and this move only goes to the right.
    session.duringTheLastChecks { [unowned session] in session.key("W") }

    let move = try session.move(owner, to: DesktopPoint(x: 610, y: 450), by: .right)

    #expect(move.outcome == .withheld(owner))
    #expect(mouse.types == [.leftMouseDown, .leftMouseDragged])
    #expect(session.output.isAvailable)

    session.key("W", .up)
    #expect(try session.move(owner, to: DesktopPoint(x: 620, y: 450), by: .right).outcome == .moved(owner))
    session.key("D", .up)
    session.key("Space", .up)
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(mouse.types == [.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp])
    #expect(session.kernel.pointerButtonCleanupLedgerIsEmpty)
}

/// Only the keys can change from no to yes in the last moment. So the output asks once more, after the keys, whether
/// it may post at all.
@Test("A step that the keys permit is still not posted when Arpino may not post any more",
      arguments: [DragStep.pickUp, .move], [true, false])
func stepIsNotPostedAfterThePermissionWasLost(step: DragStep, afterTheKeys: Bool) throws {
    let session = try DragSession()
    let kernel = session.kernel, output = session.output, mouse = session.mouse
    let held = step == .move ? try session.startDragWithKeys() : nil
    if held == nil { session.key("Space") }
    session.duringTheLastChecks(afterTheKeys: afterTheKeys) { [authority = session.authority] in
        authority.value = pointerAuthority(hasPermission: false)
    }
    mouse.beforeRecovery.once {
        // Until the release has arrived, the button counts as held.
        #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)
        #expect(!output.isAvailable)
    }

    let answer = if let held {
        try session.move(held, to: DesktopPoint(x: 610, y: 450), by: .right)
    } else {
        try session.drag(.begin(button: .primary), held: session.holding("Space", mayBeUp: true))
    }

    #expect(answer.outcome == .failedAndCleaned)
    #expect(session.allButtonsAreUp())
    // Only a button that is down has to be released.
    #expect(mouse.beforeRecovery.runs == (held == nil ? 0 : 1))
    mouse.beforeRecovery.clear()
    #expect(mouse.types == (held == nil ? [] : [.leftMouseDown, .leftMouseDragged, .leftMouseUp]))
}

// MARK: - The place of the press

/// Where the pointer is when the button goes down. No event has said so in time.
enum PointerBeforeThePress: CaseIterable, Sendable {
    case stays
    /// The hand has moved it before the step begins, or while Arpino asks for the last time.
    case hasMoved, movesLate
    /// It cannot be read.
    case isUnreadable

    /// Runs during the next step.
    func change(_ mouse: FakeMouse) {
        let elsewhere = DesktopPoint(x: 1_300, y: 40)
        switch self {
        case .stays: break
        case .hasMoved: mouse.pointer = elsewhere
        case .movesLate: mouse.duringQuestion.once { mouse.pointer = elsewhere }
        case .isUnreadable: mouse.pointer = nil
        }
    }
}

/// The hand can still roll a trackball while the key goes down.
@Test("The press of a mouse-button key goes where the pointer was when the key went down",
      arguments: PointerBeforeThePress.allCases)
func pressGoesToItsPlace(pointer: PointerBeforeThePress) throws {
    let session = try DragSession(), askedAbout = Collector<DesktopPoint>()
    let place = DesktopPoint(x: 600, y: 450)
    pointer.change(session.mouse)
    let request = session.request(.begin(button: .primary, place: place)), answers = Collector<PointerDragOutcome>()
    session.kernel.performDrag(request, checks: RuntimeSubmissionChecks(probe: { place, _ in
        askedAbout.append(place)
        return true
    })) { answers.append($0.outcome) }
    #expect(try answers.first().heldOwner != nil && askedAbout.values == [place])
    #expect(session.mouse.events.map(\.location) == [CGPoint(x: 600, y: 450)])
}

@Test("Without a place, the press goes where the pointer is, and it needs a pointer that can be read",
      arguments: [DesktopPoint(x: 1_383.9, y: 21.2), nil])
func pressWithoutAPlace(pointer: DesktopPoint?) throws {
    let session = try DragSession()
    session.mouse.pointer = pointer
    #expect((try session.drag(.begin(button: .primary)).outcome.heldOwner != nil) == (pointer != nil))
    #expect(session.mouse.events.map(\.location) == (pointer == nil ? [] : [postedPointerTarget]))
}

/// How a drag key picks up: in which mode, and whether it holds or toggles.
enum DragPickupMode: CaseIterable, Sendable { case freeHold, freeToggle, gridHold, gridToggle }

/// The pickup must not press on another icon.
@Test("The press of a drag key goes where its own move has put the pointer",
      arguments: DragPickupMode.allCases, PointerBeforeThePress.allCases)
func pickupPressesWhereItsMovePutThePointer(mode: DragPickupMode, pointer: PointerBeforeThePress) throws {
    let holds = mode == .freeHold || mode == .gridHold
    let dragKey = DragControl(key: "U", gesture: holds ? .hold : .toggle)
    let session = try DragSession(
        keyMap: .testing(settings: .testing.with(\.dragControl, dragKey)),
        freeMode: mode == .freeHold || mode == .freeToggle)
    let kernel = session.kernel, mouse = session.mouse
    mouse.pointer = DesktopPoint(x: 700, y: 400)
    guard case .dragKeyPressed(let press) = session.key("U").intent else { throw SessionRefused() }
    try #require(kernel.prepareKeyDrag(press))
    if !holds { #expect(session.key("U", .up).intent == .dragKeyReleased(press)) }
    let move = PointerEffectRequest(
        effectID: "move-to-the-target", session: session.token, generations: session.nextGenerations(),
        plan: .moveOnly(target: nativePointerTarget), completionPolicy: .continueDragPickup)
    try #require(kernel.armPointerEffect(move))
    #expect(try kernel.startPointerEffect(move).first().outcome == .committed)
    #expect(mouse.events == [PostedPointerEvent(.mouseMoved, at: postedPointerTarget)])

    pointer.change(mouse)
    let held = holds ? try session.holding(.dragKey(press, mayBeUp: true)) : nil
    let owner = try #require(session.drag(.begin(button: .primary), held: held).outcome.heldOwner)
    #expect(mouse.events.last?.location == postedPointerTarget)
    mouse.pointer = nativePointerTarget
    #expect(try session.drag(.release(owner: owner), held: held).outcome == .released(owner))
    #expect(mouse.types == clickEventTypes(1))
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
}
