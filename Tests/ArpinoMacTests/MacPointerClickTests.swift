import AppKit
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// A click from the check of its request to its last event.

/// The question can take long. So everything is checked once more after the answer.
@Test("Each event of a click is checked after macOS was asked for permission, not only before",
      arguments: LostAuthority.allCases, 0...1)
func clickIsCheckedAfterMacOSWasAskedForPermission(lost: LostAuthority, posted: Int) throws {
    let mouse = FakeMouse()
    let authority = ClickAuthority()
    let click = try ArmedPointerEffect(output: pointerOutput(mouse, authority: { authority.output.value }))
    authority.kernel.value = click.kernel
    // The change happens while macOS thinks about its answer, for the move or for the press.
    mouse.duringQuestion.once(atPass: posted + 1) {
        authority.lose(lost)
        if lost == .accessibility { mouse.permitsPlannedEvents.value = false }
    }

    let answer = try click.perform(isWanted: { authority.isWanted.value })

    let isValid = lost == .nothing
    #expect((answer.outcome == .committed) == isValid)
    #expect(mouse.types == (isValid ? clickEventTypes(1) : Array([.mouseMoved].prefix(posted))))
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
}

@Test("A click posts a move, a press and a release of its own button, at a whole point",
      arguments: fiveNativeButtonCases)
func clickPostsMovePressAndReleaseOfItsButton(mapping: (PointerButton, CGEventType, CGEventType, Int64)) {
    let (button, down, up, number) = mapping
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let plan = PointerEffectPlan.moveAndClick(target: nativePointerTarget, button: button)
    let request = nativePointerRequest(plan: plan)
    let submissions = Locked(0)
    #expect(output.begin(request) == .ready)
    for primitive in plan.primitives {
        #expect(output.step(primitive) { submissions.increment() } == .posted)
    }
    #expect(mouse.events == [
        PostedPointerEvent(.mouseMoved, at: postedPointerTarget),
        PostedPointerEvent(down, at: postedPointerTarget, buttonNumber: number, clickState: 1),
        PostedPointerEvent(up, at: postedPointerTarget, buttonNumber: number, clickState: 1),
    ])
    #expect(submissions.value == 3)
    // The button is up, so there is nothing to recover.
    #expect(output.releaseForRecovery(button, expectedOwner: request) == .failedBeforePosting)
    output.finish(effectID: request.effectID)
    #expect(output.begin(nativePointerRequest(effectID: "next", plan: plan)) == .ready)
}

@Test("The output names the place of each first press before it, and says right after it that macOS has it")
func outputAnnouncesEachPress() {
    let mouse = FakeMouse(), places = Collector<DesktopPoint>()
    let eventsBefore = Collector<Int>(), eventsAfter = Collector<Int>()
    let output = pointerOutput(mouse, pressWillFollow: { place in
        places.append(place)
        eventsBefore.append(mouse.events.count)
        return { eventsAfter.append(mouse.events.count) }
    })
    let place = DesktopPoint(x: postedPointerTarget.x, y: postedPointerTarget.y)
    #expect(output.perform(nativePointerRequest(plan: .moveOnly(target: nativePointerTarget))) == [.posted])
    #expect(output.perform(requestInFreeMode(.lineScrollOnly(.init(horizontal: 0, vertical: 1)))) == [.posted])
    #expect(places.values.isEmpty)

    let doubleClick = PointerEffectPlan.moveAndClick(target: nativePointerTarget, count: .two)
    #expect(output.perform(nativePointerRequest(plan: doubleClick)).count == 5)
    #expect(output.perform(clickThatEndsFreeMode).count == 2)
    let owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    #expect(output.dragStep(.move(to: nativePointerTarget), owner) == .posted)
    #expect(output.dragStep(.buttonUp, owner) == .posted)
    #expect(places.values == [place, place, place])
    #expect(eventsBefore.values == [3, 7, 9] && eventsAfter.values == [4, 8, 10])
}

@Test("The question which app gets a press comes before the last look at its place", arguments: [true, false])
func pressNoticeBeforeTheLastLook(isDrag: Bool) throws {
    let order = Collector<String>()
    let output = pointerOutput(pressWillFollow: { _ in
        order.append("app")
        return { order.append("press") }
    })
    let look: @Sendable (DesktopPoint) -> Bool = { _ in
        order.append("place")
        return true
    }
    if isDrag {
        #expect(output.postDrag(.buttonDown, owner: nativeDragOwner(), from: nil, submissionProbe: look,
                                submissionIsCurrent: { true }, holdIsCurrent: { true }, didSubmit: {}) == .posted)
    } else {
        try #require(output.begin(clickThatEndsFreeMode) == .ready)
        #expect(output.post(.buttonDown(.primary), submissionProbe: look, submissionIsCurrent: { true },
                            didSubmit: { _ in }) == .posted)
    }
    #expect(order.values == ["app", "place", "press"])
}

@Test("As soon as macOS has a move, the kernel hears where the pointer was before it, however late the move is",
      arguments: [FakeMouse.Fate.arrives, .isLate(400), .isTaken])
func startOfAMove(fate: FakeMouse.Fate) throws {
    let start = DesktopPoint(x: 500, y: 400), mouse = FakeMouse(pointer: start), starts = Collector<DesktopPoint?>()
    mouse.next(fate)
    let output = pointerOutput(mouse), request = nativePointerRequest(plan: .moveOnly(target: nativePointerTarget))
    let time = mouse.nowNanoseconds
    try #require(output.begin(request) == .ready)
    _ = output.post(.move(to: nativePointerTarget), submissionProbe: { _ in true }, submissionIsCurrent: { true }) {
        #expect(mouse.events.count == 1 && mouse.nowNanoseconds == time)
        starts.append($0)
    }
    #expect(starts.values == [start])
}

@Test("Nobody hears that macOS has a press if the last check has refused it")
func refusedPressIsNotReported() throws {
    let announced = Locked(0), reported = Locked(0)
    let output = pointerOutput(pressWillFollow: { _ in
        announced.increment()
        return { reported.increment() }
    })
    try #require(output.begin(clickThatEndsFreeMode) == .ready)
    #expect(output.step(.buttonDown(.primary), isWanted: { false }) == .failedBeforePosting)
    #expect(announced.value == 1 && reported.value == 0)
}

@Test("A click needs a target on a display, and displays that have not changed",
      arguments: fiveNativeButtonCases.map(\.0))
func clickNeedsATargetOnADisplayThatIsCurrent(button: PointerButton) {
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    // The display ends at x = 1440.
    for (target, answer) in [
        (DesktopPoint(x: .infinity, y: 1), .unavailable), (DesktopPoint(x: 1, y: .nan), .unavailable),
        (DesktopPoint(x: -100_000, y: 1), .stale), (DesktopPoint(x: 1_440, y: 20), .stale),
    ] as [(DesktopPoint, PointerEffectPreparationResult)] {
        #expect(output.begin(nativePointerRequest(plan: .moveAndClick(target: target, button: button))) == answer)
    }
    let plan = PointerEffectPlan.moveAndClick(target: nativePointerTarget, button: button)
    for generation in [10, 12] as [UInt64] {
        #expect(output.begin(nativePointerRequest(displayGeneration: generation, plan: plan)) == .stale)
    }
    #expect(mouse.events.isEmpty)
}

// MARK: - Events that are late or lost

/// macOS keeps the order. So the next event of the click waits behind a late one, and Arpino has nothing to repair.
@Test("A click on a plain spot is done although its move and its press are late",
      arguments: [.isLate(20), .isLate(400), .isHeldUp(400)] as [FakeMouse.Fate])
func clickIsDoneAlthoughItsEventsAreLate(fate: FakeMouse.Fate) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400))
    mouse.next(fate, fate)
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    #expect(try click.perform().outcome == .committed)
    #expect(mouse.types == clickEventTypes(1))
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
    // Nobody is asked about the spot, so nobody listens for the move. The release is another matter.
    #expect(mouse.listeners.count == mouse.markers.count)
}

@Test("If macOS is late with a whole click, the pointer does not go back to where it was before",
      arguments: [PointerClickCount.one, .two, .three])
func lateClickKeepsThePointer(count: PointerClickCount) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400))
    mouse.next(.isLate(400))
    let click = try ArmedPointerEffect(
        output: pointerOutput(mouse), plan: .moveAndClick(target: nativePointerTarget, count: count))
    #expect(try click.perform().outcome == .committed)
    let place = CGPoint(x: 1_384, y: 21)
    #expect(!mouse.markers.isEmpty && mouse.delivered.dropFirst().allSatisfy { $0.location == place })
}

/// Free Mode has steered to the button, and another program still holds these moves up.
@Test("After a late click, the pointer does not go back to a place where it was before the press",
      arguments: [true, false])
func lateReleaseKeepsThePointer(isButtonKey: Bool) {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400)), output = pointerOutput(mouse)
    let place = DesktopPoint(x: 600, y: 500)
    mouse.next(.isHeldUp(70), .isHeldUp(140))
    for goal in [DesktopPoint(x: 550, y: 450), place] {
        #expect(output.perform(nativePointerRequest(plan: .moveOnly(target: goal))) == [.posted])
    }
    if isButtonKey {
        let owner = nativeDragOwner()
        #expect(output.dragStep(.buttonDown, owner) == .posted && output.dragStep(.buttonUp, owner) == .posted)
    } else {
        #expect(output.perform(nativePointerRequest(plan: .click(at: place), mode: .free)) == [.posted, .posted])
    }
    #expect(mouse.markers == [.init(point: place)] && mouse.pointer == place)
}

@Test("A marker follows only a release, and only if nobody has seen the button go down and up again",
      arguments: 0...3)
func markerOnlyBehindARelease(late: Int) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400))
    let fates = (0..<3).map { $0 == late ? FakeMouse.Fate.isLate(100) : .arrives }
    mouse.next(fates[0], fates[1], fates[2])
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    #expect(try click.perform().outcome == .committed)
    #expect(mouse.markers == ([1, 2].contains(late) ? [.init(point: DesktopPoint(x: 1_384, y: 21))] : []))
}

/// The hand can also take it back to where it was before the click.
@Test("The marker behind a release does not pull the pointer back to the click, wherever the hand has taken it",
      arguments: [DesktopPoint(x: 700, y: 400), DesktopPoint(x: 500, y: 400)], [.arrives, .isHeldUp(110)]
          as [FakeMouse.Fate])
func markerLeavesThePointerWithTheHand(hand: DesktopPoint, press: FakeMouse.Fate) {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400)), output = pointerOutput(mouse)
    mouse.next(.arrives, press, .isHeldUp(110))
    // macOS has the release, and the hand goes on.
    mouse.afterPosting.once(atPass: 3) { mouse.pointer = hand }
    #expect(output.perform(nativePointerRequest()) == [.posted, .posted, .posted])
    #expect(mouse.markers == [.init(point: hand)] && mouse.pointer == hand)
}

@Test("Once a press was seen, no move from before it is on its way, and the marker stays with the hand")
func markerAfterAPressThatWasSeen() {
    let mouse = FakeMouse(), output = pointerOutput(mouse), place = DesktopPoint(x: 500, y: 400)
    #expect(output.perform(nativePointerRequest(plan: .moveOnly(target: place))) == [.posted])
    mouse.next(.arrives, .arrives, .isHeldUp(110))
    mouse.duringWaitForButton.once(atPass: 2) { mouse.pointer = place }
    #expect(output.perform(nativePointerRequest()) == [.posted, .posted, .posted])
    #expect(mouse.markers == [.init(point: place)] && mouse.pointer == place)
}

/// Many controls show something else as soon as the pointer is over them. But the pointer is there before any other
/// program gets the move.
@Test("Arpino asks about a control only once its app has the move. If that takes too long, nothing is clicked",
      arguments: [
    .arrives, .isLate(100), .isLate(400), .isLate(700), .isHeldUp(100), .isHeldUp(400), .isHeldUp(700), .isTaken,
] as [FakeMouse.Fate])
func lookWaitsForTheMove(fate: FakeMouse.Fate) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400)), seen = Collector<CGPoint?>()
    mouse.next(fate)
    let click = try ArmedPointerEffect(output: pointerOutput(mouse), placeIsChecked: true)
    let answers = Collector<PointerEffectAcknowledgement>()
    let checks = RuntimeSubmissionChecks(probe: { _, isPress in
        if isPress { seen.append(mouse.delivered.last?.location) }
        return true
    })
    click.kernel.performPointerEffect(click.request, checks: checks) { answers.append($0) }
    let answer = try answers.first()
    let isInTime = switch fate {
    case .arrives: true
    case .isLate(let milliseconds), .isHeldUp(let milliseconds): milliseconds < 500
    case .isTaken: false
    }
    #expect(answer.outcome == (isInTime ? .committed : .failedAndCleaned) && answer.moveHasFailed != isInTime)
    #expect(seen.values == (isInTime ? [postedPointerTarget] : []))
    #expect(mouse.types == (isInTime ? clickEventTypes(1) : [.mouseMoved]))
    #expect(mouse.listeners == [.mouseMoved] && mouse.markers.isEmpty)
}

/// Why Arpino cannot ask about a control.
enum NoQuestion: CaseIterable, Sendable {
    /// An app keeps the pointer in its place.
    case pointerIsFixed
    /// macOS does not let Arpino listen for the move.
    case nobodyMayListen
}

@Test("If Arpino cannot ask about a control, nothing is clicked. A click on a plain spot needs no question",
      arguments: NoQuestion.allCases, [true, false])
func clickWithoutAQuestion(reason: NoQuestion, placeIsChecked: Bool) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400))
    switch reason {
    case .pointerIsFixed: mouse.pointerIsFixed = true
    case .nobodyMayListen: mouse.permitsListening.value = false
    }
    let click = try ArmedPointerEffect(output: pointerOutput(mouse), placeIsChecked: placeIsChecked)
    let answer = try click.perform()
    #expect((answer.outcome == .committed) != placeIsChecked && answer.moveHasFailed == placeIsChecked)
    #expect(mouse.types == (placeIsChecked ? reason == .pointerIsFixed ? [.mouseMoved] : [] : clickEventTypes(1)))
}

/// A tool can have a use of its own for the middle button. Then the button never reaches the apps, and the click must
/// not end as a failure that closes the mode.
@Test("A click is done although another program takes some of its events", arguments: [
    [.isTaken], [.arrives, .isTaken], [.isTaken, .isTaken], [.arrives, .isTaken, .isTaken],
] as [[FakeMouse.Fate]])
func clickIsDoneAlthoughAnotherProgramTakesItsEvents(fates: [FakeMouse.Fate]) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 500, y: 400))
    mouse.next(fates[0], fates.count > 1 ? fates[1] : .arrives, fates.count > 2 ? fates[2] : .arrives)
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    let start = mouse.nowNanoseconds
    #expect(try click.perform().outcome == .committed)
    #expect(mouse.types == clickEventTypes(1))
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
    // Arpino waits 50 ms for each event that does not show itself, and its last look can come a little later.
    #expect(mouse.nowNanoseconds - start < 170_000_000)
}

/// The time for a double click counts from its first press.
@Test("A double click is complete although its first press is late")
func doubleClickWithALatePress() throws {
    let mouse = FakeMouse()
    mouse.next(.arrives, .isLate(90))
    let click = try ArmedPointerEffect(
        output: pointerOutput(mouse, doubleClickInterval: { 0.5 }),
        plan: .moveAndClick(target: nativePointerTarget, count: .two))
    #expect(try click.perform().outcome == .committed)
    #expect(mouse.types == clickEventTypes(2))
}

/// What comes next depends on such a move: Free Mode opens where the pointer is, and the drag key picks up what is
/// there. Other programs do not matter for that, because macOS keeps the order.
@Test("A move without a click may take half a second. If the pointer is not there by then, the mode closes",
      arguments: [.isLate(20), .isLate(400), .isLate(700), .isHeldUp(700), .isTaken] as [FakeMouse.Fate],
      [true, false])
func moveAloneMustArrive(fate: FakeMouse.Fate, isInFreeMode: Bool) throws {
    let start = DesktopPoint(x: 100, y: 100), mouse = FakeMouse(pointer: start)
    mouse.next(fate)
    let session = try KernelSession(output: pointerOutput(mouse))
    let answer = try session.perform(
        .moveOnly(target: nativePointerTarget),
        completionPolicy: isInFreeMode ? .continueFreeModeSession : .endSession)
    let isInTime = fate != .isLate(700)
    #expect(answer.outcome == (isInTime ? .committed : .failedAndCleaned) && answer.moveHasFailed != isInTime)
    #expect(mouse.pointer == (isInTime ? DesktopPoint(x: 1_384, y: 21) : start))
    // Only an open mode has a watchdog.
    #expect((session.kernel.runtimeHeartbeatWatchdogTick() == .inactive) != (isInTime && isInFreeMode))
    #expect(mouse.types == [.mouseMoved] && mouse.markers.isEmpty)
}

@Test("If an app keeps the pointer in its place, a move without a click has failed")
func moveWithAFixedPointer() throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 100, y: 100))
    mouse.pointerIsFixed = true
    let session = try KernelSession(output: pointerOutput(mouse))
    let answer = try session.perform(
        .moveOnly(target: nativePointerTarget), completionPolicy: .continueFreeModeSession)
    #expect(answer.outcome == .failedAndCleaned && answer.moveHasFailed)
}

@Test("A move is done also if the hand takes the pointer on at once", arguments: [true, false])
func handMovesOn(placeIsChecked: Bool) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 100, y: 100)), hand = DesktopPoint(x: 1_300, y: 80)
    mouse.hand = hand
    let move = try ArmedPointerEffect(
        output: pointerOutput(mouse), plan: .moveOnly(target: nativePointerTarget), placeIsChecked: placeIsChecked)
    #expect(try move.perform().outcome == .committed && mouse.pointer == hand)
}

/// The first look is for the move, and then the person cancels and takes the mouse.
@Test("After a move is cancelled, nothing of Arpino moves the pointer any more", arguments: [true, false])
func nothingMovesThePointerAfterACancel(placeIsChecked: Bool) throws {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 100, y: 100)), hand = DesktopPoint(x: 620, y: 580)
    mouse.pointerIsFixed = true
    let move = try ArmedPointerEffect(
        output: pointerOutput(mouse), plan: .moveOnly(target: nativePointerTarget), placeIsChecked: placeIsChecked)
    mouse.duringWaitForMove.once { [kernel = move.kernel] in
        mouse.pointerIsFixed = false
        mouse.pointer = hand
        kernel.forceFailOpen()
    }
    #expect(try move.perform().outcome == .failedAndCleaned)
    #expect(mouse.pointer == hand && mouse.types == [.mouseMoved] && mouse.markers.isEmpty)
}

@Test("A release may take half a second. After that it is not confirmed, and Arpino sends another one",
      arguments: fiveNativeButtonCases, [.isLate(300), .isLate(700), .isHeldUp(300), .isHeldUp(700)]
      as [FakeMouse.Fate])
func releaseMayTakeHalfASecond(
    mapping: (PointerButton, CGEventType, CGEventType, Int64), fate: FakeMouse.Fate
) throws {
    let (button, down, up, number) = mapping
    let mouse = FakeMouse()
    mouse.next(.arrives, .arrives, fate)
    let click = try ArmedPointerEffect(
        output: pointerOutput(mouse), plan: .moveAndClick(target: nativePointerTarget, button: button))

    let answer = try click.perform()

    let isInTime = fate == .isLate(300) || fate == .isHeldUp(300)
    #expect(answer.outcome == (isInTime ? .committed : .failedAndCleaned))
    #expect(answer.presses == 1)
    #expect(mouse.types == [.mouseMoved, down, up] + (isInTime ? [] : [up]))
    #expect(mouse.events.dropFirst().allSatisfy { $0.buttonNumber == number })
    #expect(!mouse.isDown(button))
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
}

@Test("A move without a click posts one event")
func moveWithoutAClickPostsOneEvent() {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 640, y: 480))
    let output = pointerOutput(mouse)
    #expect(output.perform(nativePointerRequest(plan: .moveOnly(target: nativePointerTarget))) == [.posted])
    #expect(mouse.events == [PostedPointerEvent(.mouseMoved, at: postedPointerTarget)])
}

@Test("A click without a move is only possible as the click that ends Free Mode")
func clickWithoutAMoveOnlyEndsFreeMode() {
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { twoDisplayPointerAuthority })
    let click = PointerEffectPlan.click(at: nativePointerTarget)
    let refused = [
        requestInFreeMode(.click(at: nativePointerTarget, button: .secondary)),
        nativePointerRequest(plan: click, mode: .grid),
        nativePointerRequest(plan: click, mode: .quick),
        nativePointerRequest(plan: click, mode: .free, completionPolicy: .continueFreeModeSession),
    ]
    for request in refused {
        #expect(output.begin(request) == .unavailable)
        output.finish(effectID: request.effectID)
    }
    #expect(mouse.events.isEmpty)
    #expect(output.begin(clickThatEndsFreeMode) == .ready)
}

@Test("A click stops when something changes between its events, and a held button is let go where the pointer is",
      arguments: 0...2, [LostAuthority.permission, .capabilityGeneration, .displays])
func clickStopsWhenSomethingChangesBetweenItsEvents(posted: Int, lost: LostAuthority) {
    let authority = ClickAuthority()
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { authority.output.value })
    let request = nativePointerRequest()
    let steps = request.plan.primitives
    #expect(output.begin(request) == .ready)
    for step in steps.prefix(posted) { #expect(output.step(step) == .posted) }

    authority.lose(lost)
    mouse.pointer = DesktopPoint(x: 500, y: 400)

    #expect(!output.isAvailable)
    #expect(output.step(steps[posted]) == .failedBeforePosting)
    // Two events are the move and the press, so then the button is down.
    let isHeld = posted == 2
    #expect(output.releaseForRecovery(.primary, expectedOwner: request) == (isHeld ? .posted : .failedBeforePosting))
    #expect(mouse.types == Array(clickEventTypes(1).prefix(isHeld ? 3 : posted)))
    if isHeld {
        #expect(mouse.events.last == PostedPointerEvent(.leftMouseUp, at: CGPoint(x: 500, y: 400), clickState: 1))
    }
}

@Test("The output takes no request while Pointer Actions is off")
func outputTakesNoRequestWhilePointerActionsAreOff() {
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { pointerAuthority(isOpen: false) })
    #expect(!output.isAvailable)
    #expect(output.begin(nativePointerRequest()) == .unavailable)
    #expect(mouse.events.isEmpty)
}

@Test("A recovery release and a planned event ask macOS different questions", arguments: [true, false], [true, false])
func releaseAndPlannedEventAskDifferentQuestions(mayRelease: Bool, mayPlan: Bool) {
    let mouse = FakeMouse()
    let output = pointerOutput(mouse), request = nativePointerRequest()
    #expect(output.begin(request) == .ready)
    for step in request.plan.primitives.dropLast() { #expect(output.step(step) == .posted) }

    mouse.permitsPlannedEvents.value = mayPlan
    mouse.permitsRecovery.value = mayRelease
    #expect(output.releaseForRecovery(.primary, expectedOwner: request)
        == (mayRelease ? .posted : .failedBeforePosting))
    #expect(mouse.isDown(.primary) == !mayRelease)
    output.finish(effectID: request.effectID)
    mouse.permitsRecovery.value = true
    if !mayRelease { #expect(output.releaseForRecovery(.primary, expectedOwner: request) == .posted) }
    #expect(output.perform(nativePointerRequest(plan: .moveOnly(target: nativePointerTarget)))
        == [mayPlan ? .posted : .failedBeforePosting])
}

@Test("Each step of a click and of a drag needs macOS's permission at its own moment", arguments: 0..<3)
func everyPlannedEventNeedsThePermission(refused: Int) {
    func mouseThatRefuses() -> FakeMouse {
        let mouse = FakeMouse()
        mouse.duringQuestion.once(atPass: refused + 1) { mouse.permitsPlannedEvents.value = false }
        return mouse
    }
    let expected = (0..<3).map { $0 < refused ? PointerPrimitiveOutputResult.posted : .failedBeforePosting }

    let clicking = mouseThatRefuses()
    #expect(pointerOutput(clicking).perform(nativePointerRequest()) == expected)
    #expect(clicking.types == Array(clickEventTypes(1).prefix(refused)))

    let dragging = mouseThatRefuses()
    let output = pointerOutput(dragging), owner = nativeDragOwner()
    let steps: [PointerDragPrimitive] = [.buttonDown, .move(to: nativePointerTarget), .buttonUp]
    #expect(steps.map { output.dragStep($0, owner) } == expected)
    #expect(dragging.types == Array([.leftMouseDown, .leftMouseDragged, .leftMouseUp].prefix(refused)))
}

@Test("The output posts the steps of its request and no other step")
func onlyTheStepsOfTheRequestArePosted() {
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let click = nativePointerRequest(effectID: "click")
    #expect(output.begin(click) == .ready)
    #expect(output.step(.scroll(.init(horizontal: 1, vertical: 0))) == .failedBeforePosting)
    for step in click.plan.primitives { #expect(output.step(step) == .posted) }
    output.finish(effectID: click.effectID)

    let delta = PointerPixelScrollDelta(horizontal: -2, vertical: 3)
    let scroll = nativePointerRequest(effectID: "scroll", plan: .scrollOnly(delta))
    #expect(output.begin(scroll) == .ready)
    #expect(output.step(.scroll(.init(horizontal: 101, vertical: 0))) == .failedBeforePosting)
    #expect(output.step(.scroll(delta)) == .posted)
    output.finish(effectID: scroll.effectID)
    #expect(mouse.types == clickEventTypes(1) + [.scrollWheel])
}

@Test("An event is posted at the nearest whole point that is on its display", arguments: [
    (DesktopPoint(x: 101.5, y: 99.5), CGPoint(x: 102, y: 100)),
    // The display is 1440 by 900 points, so its last point is (1439, 899).
    (DesktopPoint(x: 1_439.9, y: 899.9), CGPoint(x: 1_439, y: 899)),
])
func eventIsPostedAtTheNearestWholePointOfItsDisplay(target: DesktopPoint, expected: CGPoint) {
    let mouse = FakeMouse()
    #expect(pointerOutput(mouse).perform(nativePointerRequest(plan: .moveOnly(target: target))) == [.posted])
    #expect(mouse.events.map(\.location) == [expected])
}

// MARK: - Double and triple clicks

@Test("Each press of a double or triple click carries its number, and so does its release",
      arguments: fiveNativeButtonCases, [PointerClickCount.one, .two, .three])
func eachPressOfADoubleOrTripleClickIsCounted(
    mapping: (PointerButton, CGEventType, CGEventType, Int64), count: PointerClickCount
) {
    let (button, down, up, number) = mapping
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let results = output.perform(nativePointerRequest(
        plan: .moveAndClick(target: nativePointerTarget, button: button, count: count)))

    #expect(results == Array(repeating: .posted, count: 1 + 2 * count.rawValue))
    #expect(mouse.types == clickEventTypes(count.rawValue, down: down, up: up))
    #expect(mouse.events.dropFirst().allSatisfy { $0.buttonNumber == number })
    #expect(mouse.events.map(\.clickState) == [0] + (1...Int64(count.rawValue)).flatMap { [$0, $0] })
    #expect(mouse.events.allSatisfy { $0.sourceMarker == MacEventIdentity.sourceMarker })
    #expect(output.isAvailable)
}

/// Where a double click loses time.
enum DoubleClickDelay: CaseIterable, Sendable {
    /// macOS takes long to post the first press.
    case duringTheFirstPress
    case betweenTheClicks
    /// macOS takes long to say whether it permits the second press.
    case beforeTheSecondPress
}

/// macOS would take the second press for a new single click.
@Test("The second press of a double click is not posted when it comes too late",
      arguments: DoubleClickDelay.allCases)
func secondPressThatComesTooLateIsNotPosted(delay: DoubleClickDelay) {
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, doubleClickInterval: { 0.05 })
    // The time counts from the first press, not from its release.
    switch delay {
    case .duringTheFirstPress: mouse.afterPosting.once(atPass: 2) { mouse.wait(milliseconds: 51) }
    case .beforeTheSecondPress: mouse.duringQuestion.once(atPass: 4) { mouse.wait(milliseconds: 51) }
    case .betweenTheClicks: break
    }
    let request = nativePointerRequest(plan: .moveAndClick(target: nativePointerTarget, count: .two))
    let steps = request.plan.primitives
    #expect(output.begin(request) == .ready)
    #expect(output.step(steps[0]) == .posted)
    #expect(output.step(steps[1]) == .posted)
    if delay == .betweenTheClicks { mouse.wait(milliseconds: 50) }
    #expect(output.step(steps[2]) == .posted)
    if delay == .betweenTheClicks { mouse.wait(milliseconds: 1) }

    #expect(output.step(steps[3]) == .failedBeforePosting)

    #expect(mouse.types == clickEventTypes(1))
    output.finish(effectID: request.effectID)
    #expect(output.isAvailable)
}

@Test("A double click needs a usable time limit from macOS",
      arguments: [.nan, .infinity, -1, 0, 0.000_000_000_5, Double(UInt64.max) / 1_000_000_000] as [TimeInterval],
      [PointerButton.primary, .secondary])
func doubleClickNeedsAUsableInterval(interval: TimeInterval, button: PointerButton) {
    let output = pointerOutput(doubleClickInterval: { interval })
    #expect(output.begin(nativePointerRequest(
        plan: .moveAndClick(target: nativePointerTarget, button: button, count: .two))) == .unavailable)
}
