import AppKit
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// A dragged button is always let go: when a step fails, when its release does not arrive, and when macOS refuses it for
// a time.

private let elsewhere = DesktopPoint(x: -20, y: 30)

@Test("A press that was posted needs a release, also if another program took it. One that was not posted needs none",
      arguments: [false, true])
func onlyAPostedPressNeedsARelease(wasPosted: Bool) {
    let owner = nativeDragOwner()
    let mouse = FakeMouse()
    if wasPosted { mouse.next(.isTaken) } else { mouse.permitsPlannedEvents.value = false }
    let submissions = Locked(0)
    let output = pointerOutput(mouse)

    #expect(output.dragStep(.buttonDown, owner) { submissions.increment() }
        == (wasPosted ? .posted : .failedBeforePosting))
    #expect(submissions.value == (wasPosted ? 1 : 0))
    #expect(output.releaseDragForRecovery(owner: owner) == (wasPosted ? .posted : .failedBeforePosting))
    #expect(mouse.types == (wasPosted ? [.leftMouseDown, .leftMouseUp] : []))
}

@Test("A press counts as uncertain when the permission goes away while Arpino waits for it")
func pressIsUncertainWhenThePermissionGoesDuringItsWait() {
    let authority = Locked(readyPointerAuthority)
    let mouse = FakeMouse()
    mouse.duringWaitForButton.once { authority.value = pointerAuthority(hasPermission: false) }
    let output = pointerOutput(mouse, authority: { authority.value })
    let owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .postedButUnconfirmed)
    #expect(!output.isAvailable)
    #expect(output.dragStep(.move(to: nativePointerTarget), owner) == .failedBeforePosting)
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
}

@Test("The release of a drag may take half a second. After that it is not confirmed, and Arpino sends another one",
      arguments: [300, 700] as [UInt64])
func releaseOfADragMayTakeHalfASecond(milliseconds: UInt64) throws {
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    let owner = try session.pickUp()
    mouse.next(.isLate(milliseconds))

    let answer = try session.drag(.release(owner: owner))

    let isInTime = milliseconds < 500
    #expect((answer.outcome == .released(owner)) == isInTime)
    #expect(session.allButtonsAreUp())
    #expect(!mouse.isDown(.primary))
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp] + (isInTime ? [] : [.leftMouseUp]))
}

@Test("A drag whose press is late lets go of its button only after the press",
      arguments: [.arrives, .isLate(150), .isTaken] as [FakeMouse.Fate])
func releaseAfterTheLatePressOfADrag(release: FakeMouse.Fate) throws {
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    mouse.next(.isLate(100), release)
    let owner = try session.pickUp()
    let answer = try session.drag(.release(owner: owner))
    let isTaken = release == .isTaken
    #expect((answer.outcome == .released(owner)) != isTaken)
    #expect(session.allButtonsAreUp())
    #expect((0..<1_000).allSatisfy { _ in
        mouse.wait(milliseconds: 1)
        return !mouse.isDown(.primary)
    })
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp] + (isTaken ? [.leftMouseUp] : []))
}

// MARK: - Where the button is let go

/// The hand can roll a trackball on while the key goes down and comes up. An app takes a press and a release at two
/// places for no click.
@Test("A tap of a mouse-button key presses and releases at one point, wherever the hand takes the pointer",
      arguments: [.arrives, .isLate(100), .isHeldUp(100), .isTaken] as [FakeMouse.Fate])
func tapAtOnePoint(press: FakeMouse.Fate) {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400)), output = pointerOutput(mouse)
    let owner = nativeDragOwner()
    mouse.hand = DesktopPoint(x: 520, y: 410)
    mouse.next(press)
    #expect(output.dragStep(.buttonDown, owner, from: nativePointerTarget) == .posted)
    #expect(output.dragStep(.buttonUp, owner) == .posted)
    #expect(mouse.events.map(\.location) == [postedPointerTarget, postedPointerTarget])
    #expect(mouse.events.map(\.clickState) == [1, 1])
}

/// The pointer goes along with the press. As long as nobody has seen the press, the pointer may still be elsewhere.
@Test("A button that was held for long comes up at the pointer, or where it went down if nobody has seen that",
      arguments: [.arrives, .isLate(100), .isHeldUp(100)] as [FakeMouse.Fate], [true, false])
func releaseAfterALongPress(press: FakeMouse.Fate, needsRecovery: Bool) {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400))
    let output = pointerOutput(mouse), owner = nativeDragOwner(isPickup: true)
    mouse.hand = DesktopPoint(x: 520, y: 410)
    mouse.next(press)
    #expect(output.dragStep(.buttonDown, owner, from: nativePointerTarget) == .posted)
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted && !mouse.isDown(.primary))
    #expect(mouse.events.last?.location == (press == .arrives ? CGPoint(x: 520, y: 410) : postedPointerTarget))
}

@Test("If nobody can say where the pointer is, a drag ends where its last event went",
      arguments: [true, false], [true, false])
func releaseWithoutAReadablePointer(hasMoved: Bool, needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner(isPickup: true)
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    if hasMoved { #expect(output.dragStep(.move(to: DesktopPoint(x: 700, y: 500)), owner) == .posted) }
    mouse.pointer = nil
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted)
    #expect(mouse.events.last?.location == (hasMoved ? CGPoint(x: 700, y: 500) : postedPointerTarget))
}

@Test("An item drops where its last move has gone, however late that move is",
      arguments: [.isLate(20), .isLate(400), .isHeldUp(400)] as [FakeMouse.Fate])
func releaseAfterALateMove(fate: FakeMouse.Fate) throws {
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    let owner = try session.pickUp()
    mouse.next(fate)
    #expect(try session.drag(.move(owner: owner, target: DesktopPoint(x: 700, y: 500))).outcome == .moved(owner))
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
}

/// macOS shows the place of a move once more when the move has passed the other programs. So while one of them is slow,
/// the pointer seems to go back.
@Test("An item drops at the end of its way, also while macOS shows the pointer at an earlier place",
      arguments: [true, false])
func releaseWhileThePointerSeemsToGoBack(needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.next(.isHeldUp(3), .isHeldUp(6), .isHeldUp(9))
    let way = [600.0, 650, 700].map { DesktopPoint(x: $0, y: 500) }
    for place in way { #expect(output.dragStep(.move(to: place), owner) == .posted) }
    mouse.wait(milliseconds: 4)
    #expect(mouse.pointer == way[0])
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted)
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
}

/// A program that is slower than the steps falls further and further behind.
@Test("An item drops at the end of a long way, also while macOS shows a place that is more than half a second old",
      arguments: [true, false])
func releaseAfterALongWay(needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.next(later: .isHeldUp(700))
    let way = [600.0, 650, 700].map { DesktopPoint(x: $0, y: 500) }
    for place in way {
        #expect(output.dragStep(.move(to: place), owner) == .posted)
        mouse.wait(milliseconds: 300)
    }
    #expect(mouse.pointer == way[0])
    mouse.next()
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted)
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
}

/// The first steps pass the slow program while Arpino still waits for the last one.
@Test("If a step of a long way does not arrive in time, the item drops at its goal, whatever place macOS shows by then")
func recoveryAfterALateStepOfALongWay() {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.next(.isHeldUp(400), .isHeldUp(600), .isHeldUp(700))
    let way = [600.0, 650, 700].map { DesktopPoint(x: $0, y: 500) }
    for place in way.dropLast() { #expect(output.dragStep(.move(to: place), owner) == .posted) }
    mouse.duringWaitForMove.once { mouse.pointer = way[1] }
    #expect(output.dragStep(.move(to: way[2]), owner) == .postedButUnconfirmed)
    #expect(mouse.pointer == way[0])
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
}

/// The hand has brought the pointer to the item right before the press, and the other program holds up both.
@Test("An item drops at the end of its way, also while macOS shows the pointer at the place of a late press",
      arguments: [true, false])
func releaseWhileThePointerSeemsToBeAtThePress(needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    mouse.next(.isHeldUp(80), .isHeldUp(80))
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 700, y: 500)), owner) == .posted)
    // The press has passed the other program, and the move has not.
    mouse.wait(milliseconds: 40)
    #expect(mouse.isDown(.primary))
    mouse.pointer = DesktopPoint(x: postedPointerTarget.x, y: postedPointerTarget.y)
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted)
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
}

/// The other program holds up the press, and everything before it. The hand has brought the pointer to the item, so
/// Arpino does not know the places on that way.
@Test("An item drops at the end of its way, also while macOS shows the pointer at a place from before the press",
      arguments: [true, false], [true, false])
func releaseWhileThePointerSeemsToGoBackBehindThePress(needsRecovery: Bool, pressArrivesMeanwhile: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    mouse.next(.isHeldUp(80))
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 700, y: 500)), owner) == .posted)
    mouse.pointer = DesktopPoint(x: 300, y: 300)
    // The press can also arrive just when Arpino looks for it.
    if pressArrivesMeanwhile { mouse.duringWaitForButton.once { mouse.wait(milliseconds: 80) } }
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted)
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
}

/// The person can have steered the pointer to the item a moment ago.
@Test("If an app takes the pointer back to the place of the press, the button comes up there, without one more move",
      arguments: [true, false])
func releaseWhereAnAppTakesThePointerBack(needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner(isPickup: true)
    let place = DesktopPoint(x: 600, y: 500)
    #expect(output.perform(nativePointerRequest(plan: .moveOnly(target: place))) == [.posted])
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 610, y: 500)), owner, from: place) == .posted)
    mouse.pointer = place
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted && mouse.markers.isEmpty)
    #expect(mouse.events.last?.location == CGPoint(x: 600, y: 500))
}

/// If macOS shows an earlier place of the drag after a pause of half a second, it counts as a place where somebody has
/// taken the pointer.
@Test("After its last move, an item drops where the hand or an app has taken the pointer",
      arguments: [(640, [0, 0]), (600, [0, 501]), (600, [501, 0])] as [(Double, [UInt64])], [true, false])
func releaseAfterTheHandHasMovedOn(hand: (x: Double, pauses: [UInt64]), needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    for (x, pause) in zip([600.0, 700], hand.pauses) {
        #expect(output.dragStep(.move(to: DesktopPoint(x: x, y: 500)), owner) == .posted)
        mouse.wait(milliseconds: pause)
    }
    mouse.pointer = DesktopPoint(x: hand.x, y: 500)
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted && mouse.markers.isEmpty)
    #expect(mouse.events.last?.location == CGPoint(x: hand.x, y: 500))
}

@Test("If an app stops the pointer during a drag, the item drops there", arguments: [true, false])
func releaseWhereAnAppHasStoppedThePointer(needsRecovery: Bool) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    for x in [600.0, 700] {
        #expect(output.dragStep(.move(to: DesktopPoint(x: x, y: 500)), owner) == .posted)
        mouse.pointerIsFixed = true
    }
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted && mouse.events.last?.location == CGPoint(x: 600, y: 500))
}

/// macOS can take its time for that answer.
@Test("While macOS is asked whether a drag may be let go, the next step of that drag is refused without a wait")
func stepWhileARecoveryAsks() throws {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    let asks = PausePoint(), recovery = Locked<Collector<PointerPrimitiveOutputResult>?>(nil)
    mouse.beforeRecovery.once { asks.stop() }
    mouse.duringQuestion.once {
        recovery.value = onAnotherThread { output.releaseDragForRecovery(owner: owner) }
        #expect(asks.waitUntilReached())
    }
    #expect(output.dragStep(.move(to: DesktopPoint(x: 600, y: 500)), owner) == .failedBeforePosting)
    #expect(mouse.types == [.leftMouseDown], "the release has not been posted yet")
    asks.resume()
    #expect(try recovery.value?.first() == .posted && !mouse.isDown(.primary))
}

/// Nobody can say then where a release at the pointer would drop the item.
@Test("If a move takes longer than Arpino waits, the drag ends, and the item and the pointer end where that move goes",
      arguments: [570, 700] as [UInt64])
func moveThatTakesTooLong(milliseconds: UInt64) throws {
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    let owner = try session.pickUp()
    mouse.next(.isLate(milliseconds))
    let answer = try session.drag(.move(owner: owner, target: DesktopPoint(x: 700, y: 500)))
    #expect(answer.outcome == .failedAndCleaned && answer.moveIsUncertain)
    #expect(session.allButtonsAreUp() && !mouse.isDown(.primary))
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
    #expect(mouse.pointer == DesktopPoint(x: 700, y: 500))
}

/// The release arrives after that move. At the place where the pointer still is, the item would jump back.
@Test("If a drag breaks off while a move is on its way, the item drops where that move goes, and the pointer stays",
      arguments: [nil, DesktopPoint(x: 800, y: 400)])
func recoveryDuringALateMove(hand: DesktopPoint?) {
    let mouse = FakeMouse(), goal = DesktopPoint(x: 700, y: 500)
    let output = pointerOutput(mouse), owner = nativeDragOwner()
    let recovery = Locked<PointerPrimitiveOutputResult?>(nil)
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.next(.isLate(100))
    mouse.duringWaitForMove.once {
        recovery.value = output.releaseDragForRecovery(owner: owner)
        // The drag is over, and the hand can go on.
        if let hand { mouse.pointer = hand }
    }
    #expect(output.dragStep(.move(to: goal), owner) == .postedButUnconfirmed)
    #expect(recovery.value == .posted && !mouse.isDown(.primary) && mouse.pointer == hand ?? goal)
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location == CGPoint(x: 700, y: 500))
}

@Test("A drag is let go where the pointer is now, and nothing else starts until its button is up")
func dragIsReleasedWhereThePointerIsUntilItsButtonIsUp() {
    let owner = nativeDragOwner(.secondary)
    let authority = Locked(readyPointerAuthority)
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { authority.value })
    #expect(output.dragStep(.buttonDown, owner) == .posted)

    // The release needs no permission of Arpino's own, only a place and macOS's yes.
    authority.value = pointerAuthority(isOpen: false, hasPermission: false)
    mouse.pointer = DesktopPoint(x: .nan, y: 1)
    #expect(output.releaseDragForRecovery(owner: owner) == .failedBeforePosting)
    mouse.pointer = elsewhere
    mouse.permitsRecovery.value = false
    #expect(output.releaseDragForRecovery(owner: owner) == .failedBeforePosting)
    #expect(mouse.events.count == 1)
    mouse.permitsRecovery.value = true
    mouse.next(.isTaken)
    #expect(output.releaseDragForRecovery(owner: owner) == .postedButUnconfirmed)
    authority.value = readyPointerAuthority
    #expect(!output.isAvailable)
    #expect(output.begin(nativePointerRequest()) == .unavailable)
    #expect(output.dragStep(.buttonDown, nativeDragOwner()) == .failedBeforePosting)
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(output.isAvailable)

    let release = PostedPointerEvent(.rightMouseUp, at: CGPoint(x: -20, y: 30), buttonNumber: 1)
    #expect(mouse.events.dropFirst() == [release, release])
}

@Test("When Pointer Actions is switched off, a drag is let go exactly where the pointer is",
      arguments: fiveNativeButtonCases)
func dragIsReleasedExactlyWhereThePointerIs(mapping: (PointerButton, CGEventType, CGEventType, Int64)) {
    let (button, down, up, number) = mapping
    let authority = Locked(readyPointerAuthority)
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { authority.value })
    let owner = nativeDragOwner(button)
    #expect(output.dragStep(.buttonDown, owner) == .posted)

    authority.value = pointerAuthority(isOpen: false, hasPermission: false)
    mouse.pointer = DesktopPoint(x: 101.25, y: 99.75)
    #expect(output.dragStep(.buttonUp, owner) == .failedBeforePosting)
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)

    #expect(mouse.events == [
        PostedPointerEvent(down, at: postedPointerTarget, buttonNumber: number, clickState: 1),
        PostedPointerEvent(up, at: CGPoint(x: 101.25, y: 99.75), buttonNumber: number),
    ])
}

/// A move that has passed its last check is posted first, and the release lands on that move's point. A move that is
/// still being prepared is refused, and the release does not wait for it.
@Test("A recovery release lands where the drag really is", arguments: [true, false])
func recoveryReleaseLandsWhereTheDragReallyIs(moveHasPassedItsLastCheck: Bool) throws {
    let mouse = FakeMouse(), pause = PausePoint()
    let output = pointerOutput(mouse)
    let owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    (moveHasPassedItsLastCheck ? mouse.beforePosting : mouse.duringQuestion).once { pause.stop() }

    let move = onAnotherThread { output.dragStep(.move(to: DesktopPoint(x: 1_200, y: 300)), owner) }
    #expect(pause.waitUntilReached())
    #expect(output.isAvailable)
    let recovery = onAnotherThread { output.releaseDragForRecovery(owner: owner) }
    // The recovery has begun as soon as the drag takes no further step.
    #expect(eventually { !output.isAvailable })

    if moveHasPassedItsLastCheck {
        pause.resume()
        #expect(move.waitForCount(1))
        #expect(try recovery.first() == .posted)
        #expect(mouse.types == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        #expect(mouse.events.suffix(2).map(\.location) == [CGPoint(x: 1_200, y: 300), CGPoint(x: 1_200, y: 300)])
    } else {
        #expect(try recovery.first() == .posted)
        pause.resume()
        #expect(try move.first() == .failedBeforePosting)
        #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
        #expect(mouse.events.map(\.location) == [postedPointerTarget, postedPointerTarget])
    }
    // The button is up. A second try confirms that without an event.
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(mouse.count(of: .leftMouseUp) == 1)
}

// MARK: - A release for recovery waits for nothing

@Test("A recovery release does not wait for a normal release that is still being prepared")
func recoveryDoesNotWaitForAReleaseInPreparation() throws {
    let owner = nativeDragOwner()
    let preparation = PausePoint()
    defer { preparation.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.duringQuestion.once { preparation.stop() }
    let release = onAnotherThread { output.dragStep(.buttonUp, owner) }
    try #require(preparation.waitUntilReached())

    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
    preparation.resume()
    #expect(try release.first() == .failedBeforePosting)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
}

/// What can take long right before a step of a drag is posted.
enum SlowAnswer: Sendable {
    /// macOS says whether it permits the event.
    case permission
    /// The kernel asks macOS whether a password is being typed. A release does not need to know.
    case protectedTyping
    /// The runtime reads the target.
    case target
}

@Test("Cancelling lets a drag go at once, also while its next step waits for a slow answer", arguments: [
    (DragStep.move, SlowAnswer.permission), (.move, .protectedTyping), (.move, .target),
    (.release, .permission), (.release, .target),
])
func cancellingDoesNotWaitForASlowAnswer(step: DragStep, slow: SlowAnswer) throws {
    let answer = PausePoint()
    defer { answer.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let session = try KernelSession(output: output)
    let kernel = session.kernel
    let typing = Hook(), target = Hook()
    kernel.setProtectedInputProbe { typing.pass(); return false }
    let owner = try session.pickUp()

    let question = switch slow {
    case .permission: mouse.duringQuestion
    case .protectedTyping: typing
    case .target: target
    }
    question.once { answer.stop() }
    let next = session.request(
        step == .move ? .move(owner: owner, target: nativePointerTarget) : .release(owner: owner))
    let outcomes = Collector<PointerDragOutcome>()
    let checks = RuntimeSubmissionChecks(
        heldInput: nil, probe: { _, _ in target.pass(); return true }, isCurrent: { true })
    kernel.performDrag(next, checks: checks) { outcomes.append($0.outcome) }
    try #require(answer.waitUntilReached())

    kernel.forceFailOpen()
    #expect(session.allButtonsAreUp())
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
    #expect(outcomes.values.isEmpty)

    // The answer is yes, but it comes too late.
    answer.resume()
    #expect(try outcomes.first() == .failedAndCleaned)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(output.isAvailable)
}

@Test("A press that Arpino still waits for can be let go, and does not come back afterwards")
func pressOnItsWayCanBeReleased() throws {
    let owner = nativeDragOwner()
    let waiting = PausePoint()
    defer { waiting.resume() }
    let submissions = Locked(0)
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    mouse.duringWaitForButton.once {
        // The kernel already knows that the button may be down.
        #expect(submissions.value == 1)
        waiting.stop()
    }
    let press = onAnotherThread { output.dragStep(.buttonDown, owner) { submissions.increment() } }
    try #require(waiting.waitUntilReached())

    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(output.dragStep(.buttonDown, nativeDragOwner()) == .failedBeforePosting)
    waiting.resume()
    #expect(try press.first() == .postedButUnconfirmed)
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
    #expect(output.isAvailable)
}

@Test("Cancelling lets a drag go while Arpino still waits for its press")
func cancellingReleasesADragThatWaitsForItsPress() throws {
    let waiting = PausePoint()
    defer { waiting.resume() }
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    let kernel = session.kernel
    mouse.duringWaitForButton.once { waiting.stop() }
    let answers = session.send(session.request(.begin(button: .primary)))
    try #require(waiting.waitUntilReached())
    #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(answers.values.isEmpty)

    kernel.forceFailOpen()
    kernel.drainPointerCleanupForTests()
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])

    waiting.resume()
    #expect(try answers.first().outcome == .failedAndCleaned)
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.events.count == 2)
}

// MARK: - One release at a time

@Test("While a release is on its way, nobody posts a second one")
func noSecondReleaseWhileOneIsOnItsWay() throws {
    let owner = nativeDragOwner()
    let waiting = PausePoint()
    defer { waiting.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.duringWaitForButton.once { waiting.stop() }
    let release = onAnotherThread { output.dragStep(.buttonUp, owner) }
    try #require(waiting.waitUntilReached())

    #expect(output.releaseDragForRecovery(owner: owner) == .failedBeforePosting)
    #expect(output.dragStep(.buttonDown, nativeDragOwner()) == .failedBeforePosting)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
    waiting.resume()
    #expect(try release.first() == .posted)
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(mouse.events.count == 2)
}

/// The kernel notes a release before the output refuses recovery because of it. Otherwise the kernel would count that
/// refusal as a failed try.
@Test("Until the kernel has noted a release, recovery can still let the button go")
func recoveryRightBeforeARelease() throws {
    let mouse = FakeMouse(), output = pointerOutput(mouse), owner = nativeDragOwner()
    let recovery = Collector<PointerPrimitiveOutputResult>()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    let release = output.postDrag(
        .buttonUp, owner: owner, from: nil, submissionProbe: { _ in true }, submissionIsCurrent: { true },
        holdIsCurrent: {
            Thread { recovery.append(output.releaseDragForRecovery(owner: owner)) }.start()
            return eventually { !output.isAvailable }
        }, didSubmit: {})
    #expect(try release == .failedBeforePosting && recovery.first() == .posted)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
}

@Test("Cancelling posts no second release while the normal one is on its way")
func cancellingPostsNoSecondReleaseWhileOneIsOnItsWay() throws {
    let waiting = PausePoint()
    defer { waiting.resume() }
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    let kernel = session.kernel
    let owner = try session.pickUp()
    mouse.duringWaitForButton.once { waiting.stop() }
    let answers = session.send(session.request(.release(owner: owner)))
    try #require(waiting.waitUntilReached())

    kernel.forceFailOpen()
    #expect(!session.allButtonsAreUp())
    #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(answers.values.isEmpty)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])

    waiting.resume()
    #expect(try answers.first().outcome == .failedAndCleaned)
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.events.count == 2)
}

@Test("Cancelling lets a drag go exactly once while its normal release is still being prepared",
      arguments: fiveNativeButtonCases, [false, true])
func cancellingReleasesADragWhoseReleaseIsInPreparation(
    mapping: (PointerButton, CGEventType, CGEventType, Int64), withEscape: Bool
) throws {
    let (button, down, up, number) = mapping
    let preparation = PausePoint()
    defer { preparation.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let session = try KernelSession(output: output)
    let kernel = session.kernel
    let owner = try session.pickUp(button)
    mouse.duringQuestion.once { preparation.stop() }
    let answers = session.send(session.request(.release(owner: owner)))
    try #require(preparation.waitUntilReached())
    mouse.pointer = elsewhere

    if withEscape {
        let decision = kernel.observeInput(KeyEvent(physicalKey: "Escape", phase: .down))
        #expect(decision.routing == .consume)
        #expect(decision.intent == .cancel)
    } else {
        kernel.forceFailOpen()
    }

    // The button is up, but the prepared release still has to end. No mode can open before that.
    #expect(session.allButtonsAreUp())
    #expect(throws: SessionRefused.self) { try session.reopen() }
    let events = [
        PostedPointerEvent(down, at: postedPointerTarget, buttonNumber: number, clickState: 1),
        PostedPointerEvent(up, at: CGPoint(x: -20, y: 30), buttonNumber: number),
    ]
    #expect(mouse.events == events)
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(answers.values.isEmpty)

    preparation.resume()
    #expect(try answers.first().outcome == .failedAndCleaned)
    #expect(output.dragStep(.move(to: nativePointerTarget), owner) == .failedBeforePosting)
    #expect(session.allButtonsAreUp())
    #expect(mouse.events == events)
}

/// The recovery release is posted, and Arpino still waits for it. Until then, the button counts as held.
@Test("While the recovery release of a drag is on its way, nobody posts a second one, and the refused release waits")
func refusedDragReleaseWaitsForTheRecoveryRelease() throws {
    let preparation = PausePoint(), recovery = PausePoint()
    defer { preparation.resume(); recovery.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse), counter = RecoveryCountingOutput(output)
    let session = try KernelSession(output: counter)
    let kernel = session.kernel
    let owner = try session.pickUp()
    mouse.duringQuestion.once { preparation.stop() }
    let answers = session.send(session.request(.release(owner: owner)))
    try #require(preparation.waitUntilReached())
    mouse.duringWaitForButton.once { recovery.stop() }
    kernel.forceFailOpen()
    try #require(recovery.waitUntilReached())

    preparation.resume()
    kernel.waitForTheOutput()
    kernel.drainPointerAcknowledgementsForTests()
    #expect(answers.values.isEmpty)
    #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(output.releaseDragForRecovery(owner: owner) == .failedBeforePosting)
    #expect(output.releaseDragForRecovery(owner: nativeDragOwner(.secondary)) == .failedBeforePosting)

    recovery.resume()
    #expect(try answers.first().outcome == .failedAndCleaned)
    #expect(session.allButtonsAreUp())
    #expect(counter.recoveryCalls.value == 1 && mouse.types == [.leftMouseDown, .leftMouseUp])
}

@Test("No drag starts while a step of a click is on its way, even when the click has ended")
func noDragStartsWhileAClickStepIsOnItsWay() throws {
    let waiting = PausePoint()
    defer { waiting.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let request = nativePointerRequest(plan: .moveOnly(target: nativePointerTarget))
    #expect(output.begin(request) == .ready)
    mouse.duringWaitForMove.once { waiting.stop() }
    let move = onAnotherThread { output.step(.move(to: nativePointerTarget)) }
    try #require(waiting.waitUntilReached())
    output.finish(effectID: request.effectID)
    let owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .failedBeforePosting)

    waiting.resume()
    #expect(try move.first() == .posted)
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    #expect(output.dragStep(.buttonUp, owner) == .posted)
    #expect(mouse.types == [.mouseMoved, .leftMouseDown, .leftMouseUp])
}

// MARK: - A release that macOS refuses, or that never arrives

/// What macOS does with the releases of Arpino.
enum ReleaseTrouble: CaseIterable, Sendable {
    case isRefused, isTaken

    func begin(_ mouse: FakeMouse) {
        switch self {
        case .isRefused: mouse.permitsRecovery.value = false
        case .isTaken: mouse.next(later: .isTaken)
        }
    }

    func end(_ mouse: FakeMouse) {
        mouse.permitsRecovery.value = true
        mouse.next()
    }
}

/// The steps that can fail: a refused one, and a release that never arrives.
private let failures: [(DragStep, Bool)] = [(.pickUp, false), (.move, false), (.release, false), (.release, true)]

@Test("Whichever step of a drag fails, no button stays held", arguments: failures)
func failedDragStepReleasesTheButton(failing: DragStep, wasPosted: Bool) throws {
    let mouse = FakeMouse()
    let number = try #require(DragStep.allCases.firstIndex(of: failing))
    if !wasPosted {
        mouse.duringQuestion.once(atPass: number + 1) { mouse.permitsPlannedEvents.value = false }
    }
    let output = pointerOutput(mouse)
    let session = try KernelSession(output: output)
    var answer = try session.drag(.begin(button: .primary))
    if failing != .pickUp {
        let owner = try #require(answer.outcome.heldOwner)
        answer = try session.drag(.move(owner: owner, target: nativePointerTarget))
        if failing == .release {
            #expect(answer.outcome == .moved(owner))
            if wasPosted { mouse.next(.isTaken) }
            answer = try session.drag(.release(owner: owner))
        }
    }

    #expect(answer.outcome == .failedAndCleaned)
    #expect(session.allButtonsAreUp())
    #expect(!mouse.isDown(.primary))
    let steps = [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].prefix(number + (wasPosted ? 1 : 0))
    #expect(mouse.types == steps + (failing == .pickUp ? [] : [.leftMouseUp]))
    #expect(output.isAvailable)
}

@Test("A drag stays uncertain until its button is up", arguments: ReleaseTrouble.allCases)
func dragStaysUncertainUntilItsButtonIsUp(trouble: ReleaseTrouble) throws {
    let preparation = PausePoint()
    defer { preparation.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let session = try KernelSession(output: output)
    let kernel = session.kernel
    let owner = try session.pickUp()
    mouse.duringQuestion.once { preparation.stop() }
    let answers = session.send(session.request(.release(owner: owner)))
    try #require(preparation.waitUntilReached())
    trouble.begin(mouse)

    kernel.forceFailOpen()
    #expect(!session.allButtonsAreUp())
    #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.types.contains(.leftMouseUp) == (trouble == .isTaken))

    preparation.resume()
    #expect(try answers.first().outcome == .cleanupUncertain)
    #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(try session.drag(.begin(button: .secondary)).outcome == .rejected(.invalidRequest))

    let before = mouse.types
    trouble.end(mouse)
    kernel.retryRelease()
    #expect(session.allButtonsAreUp())
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(output.isAvailable)
    #expect(mouse.types == before + [.leftMouseUp])
    #expect(mouse.events.allSatisfy { $0.buttonNumber == 0 })
}

/// The press of a click or a drag, and its release for recovery.
private struct HeldButton {
    let mouse = FakeMouse()
    let output: MacPointerEffectOutput
    let isDrag: Bool
    private let owner = nativeDragOwner()
    private let click = nativePointerRequest()

    init(isDrag: Bool) {
        self.isDrag = isDrag
        output = pointerOutput(mouse)
        if isDrag {
            #expect(output.dragStep(.buttonDown, owner) == .posted)
        } else {
            #expect(output.begin(click) == .ready)
            for step in click.plan.primitives.dropLast() { #expect(output.step(step) == .posted) }
            output.finish(effectID: click.effectID)
        }
    }

    func release() -> PointerPrimitiveOutputResult {
        isDrag ? output.releaseDragForRecovery(owner: owner)
            : output.releaseForRecovery(.primary, expectedOwner: click)
    }

    /// Nothing else begins while the button may be down.
    func expectNothingElseBegins() {
        #expect(!output.isAvailable)
        #expect(output.dragStep(.move(to: nativePointerTarget), owner) == .failedBeforePosting)
        #expect(output.dragStep(.buttonDown, nativeDragOwner()) == .failedBeforePosting)
        #expect(output.begin(nativePointerRequest()) == .unavailable)
    }

    /// After the release, a click and a drag work.
    func expectTheNextClickAndDrag() {
        #expect(output.isAvailable)
        #expect(output.perform(nativePointerRequest()) == [.posted, .posted, .posted])
        let next = nativeDragOwner()
        for step in [PointerDragPrimitive.buttonDown, .move(to: nativePointerTarget), .buttonUp] {
            #expect(output.dragStep(step, next) == .posted)
        }
    }
}

@Test("However often a release has failed, it can be tried again until the button is up",
      arguments: [false, true], ReleaseTrouble.allCases)
func releaseCanAlwaysBeTriedAgain(isDrag: Bool, trouble: ReleaseTrouble) {
    let held = HeldButton(isDrag: isDrag), mouse = held.mouse
    let pressed = mouse.types
    trouble.begin(mouse)
    for _ in 1...6 {
        #expect(held.release() == (trouble == .isTaken ? .postedButUnconfirmed : .failedBeforePosting))
    }
    held.expectNothingElseBegins()
    let releases = trouble == .isTaken ? 7 : 1

    trouble.end(mouse)
    #expect(held.release() == .posted)
    #expect(mouse.types == pressed + Array(repeating: .leftMouseUp, count: releases))
    // The button is up, so another release posts nothing. It could end a press that somebody has begun since.
    #expect(held.release() == (isDrag ? .posted : .failedBeforePosting))
    #expect(mouse.types == pressed + Array(repeating: .leftMouseUp, count: releases))
    held.expectTheNextClickAndDrag()
}

@Test("Quitting is not safe while a drag may hold its button, and safe as soon as the button is up",
      arguments: ReleaseTrouble.allCases)
func quittingIsNotSafeWhileADragMayHoldItsButton(trouble: ReleaseTrouble) throws {
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    let kernel = session.kernel
    _ = try session.pickUp()

    trouble.begin(mouse)
    kernel.forceFailOpen()
    #expect(try kernel.shutDown() == .unsafeToTerminate)
    #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)

    kernel.drainPointerOutputForTests()
    kernel.drainPointerCleanupForTests()
    let before = mouse.types
    trouble.end(mouse)
    #expect(try kernel.shutDown() == .safeToTerminate)
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.types == before + [.leftMouseUp])
}

@Test("After Accessibility was off and on again, a held drag is let go once and the next drag works",
      arguments: [true, false])
func dragsWorkAfterAccessibilityWasOffAndOnAgain(isHeld: Bool) throws {
    let mouse = FakeMouse()
    let isPermitted = Locked(true)
    let session = try KernelSession(output: pointerOutput(mouse), hasPermission: { isPermitted.value })
    let kernel = session.kernel
    let first = try session.pickUp()
    if !isHeld { #expect(try session.drag(.release(owner: first)).outcome == .released(first)) }
    mouse.beforeRecovery.once {}

    // Off: macOS refuses every event.
    mouse.permitsPlannedEvents.value = false
    mouse.permitsRecovery.value = false
    isPermitted.value = false
    kernel.permissionDidRefresh()
    for _ in 0..<3 { kernel.forceFailOpen() }
    #expect(session.allButtonsAreUp() == !isHeld)
    #expect(mouse.beforeRecovery.runs == (isHeld ? 1 : 0))
    mouse.beforeRecovery.clear()
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty == !isHeld)

    // On again.
    mouse.permitsPlannedEvents.value = true
    mouse.permitsRecovery.value = true
    isPermitted.value = true
    kernel.permissionDidRefresh()
    #expect(session.allButtonsAreUp())
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])

    try session.reopen()
    let second = try session.pickUp()
    #expect(try session.drag(.release(owner: second)).outcome == .released(second))
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp])
    #expect(try kernel.shutDown() == .safeToTerminate)
}
