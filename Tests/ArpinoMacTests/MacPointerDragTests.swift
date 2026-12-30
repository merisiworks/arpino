import AppKit
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// A drag from its press to its release.

enum DragStep: CaseIterable, Sendable { case pickUp, move, release }

/// The question can take long. So everything is checked once more after the answer.
@Test("Each step of a drag is checked after macOS was asked for permission, and a held button is let go",
      arguments: DragStep.allCases, LostAuthority.allCases)
func dragStepIsCheckedAfterMacOSWasAskedForPermission(step: DragStep, lost: LostAuthority) throws {
    let mouse = FakeMouse()
    let authority = ClickAuthority()
    let output = pointerOutput(mouse, authority: { authority.output.value })
    let session = try KernelSession(output: output)
    authority.kernel.value = session.kernel
    let held = step == .pickUp ? nil : try session.pickUp()
    mouse.duringQuestion.once {
        authority.lose(lost)
        if lost == .accessibility { mouse.permitsPlannedEvents.value = false }
    }
    let operation: PointerDragOperation = if let held {
        step == .move ? .move(owner: held, target: nativePointerTarget) : .release(owner: held)
    } else {
        .begin(button: .primary)
    }

    let answer = try session.drag(operation, isWanted: { authority.isWanted.value })

    if lost == .nothing {
        let owner = try #require(held ?? answer.outcome.heldOwner)
        let last = step == .release ? answer : try session.drag(.release(owner: owner))
        #expect(last.outcome == .released(owner))
        #expect(mouse.types == (step == .move
            ? [.leftMouseDown, .leftMouseDragged, .leftMouseUp] : [.leftMouseDown, .leftMouseUp]))
    } else {
        // The refused step posted nothing.
        #expect(answer.outcome == .failedAndCleaned)
        #expect(output.lastEarlyRefusalForTests?.stage == .finalCheck)
        #expect(session.allButtonsAreUp())
        #expect(mouse.types == (held == nil ? [] : [.leftMouseDown, .leftMouseUp]))
    }
    #expect(session.kernel.pointerButtonCleanupLedgerIsEmpty)
}

@Test("A drag posts a press, moves and a release of its own button, each at a whole point",
      arguments: fiveNativeButtonCases)
func dragPostsPressMovesAndReleaseOfItsButton(mapping: (PointerButton, CGEventType, CGEventType, Int64)) {
    let (button, down, up, number) = mapping
    let owner = nativeDragOwner(button)
    let mouse = FakeMouse(pointer: DesktopPoint(x: 640, y: 480))
    let output = pointerOutput(mouse)
    let submissions = Locked(0)

    #expect(output.dragStep(.buttonDown, owner) { submissions.increment() } == .posted)
    #expect(output.isAvailable)
    for target in [nativePointerTarget, DesktopPoint(x: 101.5, y: 99.5)] {
        #expect(output.dragStep(.move(to: target), owner) { submissions.increment() } == .posted)
    }
    mouse.pointer = DesktopPoint(x: 700, y: 500)
    #expect(output.dragStep(.buttonUp, owner) { submissions.increment() } == .posted)

    let dragged = draggedEventType(button)
    #expect(mouse.events == [
        PostedPointerEvent(down, at: CGPoint(x: 640, y: 480), buttonNumber: number, clickState: 1),
        PostedPointerEvent(dragged, at: postedPointerTarget, buttonNumber: number, clickState: 1, delta: [744, -459]),
        PostedPointerEvent(dragged, at: CGPoint(x: 102, y: 100), buttonNumber: number, clickState: 1,
                           delta: [-1_282, 79]),
        PostedPointerEvent(up, at: CGPoint(x: 700, y: 500), buttonNumber: number),
    ])
    #expect(submissions.value == 4)
    // The button is up. A late recovery posts nothing, and this owner cannot start again.
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(output.dragStep(.buttonDown, owner) == .failedBeforePosting)
    #expect(mouse.events.count == 4)
}

@Test("Each move of a drag reports the way from the last posted point or from its own start, in whole points",
      arguments: fiveNativeButtonCases.map(\.0))
func dragMovesReportTheirWay(button: PointerButton) {
    let owner = nativeDragOwner(button)
    let mouse = FakeMouse(pointer: DesktopPoint(x: 640, y: 480))
    let output = pointerOutput(mouse)

    #expect(output.dragStep(.buttonDown, owner) == .posted)
    // From here on the last posted point counts, not the pointer.
    mouse.pointer = DesktopPoint(x: 10, y: 10)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 720.4, y: 566.5)), owner) == .posted)
    // A refused move is no posted point.
    #expect(output.dragStep(.move(to: DesktopPoint(x: -100_000, y: 1)), owner) == .failedBeforePosting)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 700, y: 600)), owner) == .posted)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 700, y: 600)), owner) == .posted)
    // Free Mode counts its steps from the pointer.
    #expect(output.dragStep(
        .move(to: DesktopPoint(x: 15, y: 12)), owner, from: DesktopPoint(x: 10.4, y: 9.5)) == .posted)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 16, y: 12)), owner) == .posted)
    mouse.pointer = DesktopPoint(x: 650, y: 590)
    #expect(output.dragStep(.buttonUp, owner) == .posted)

    #expect(mouse.events.map(\.location) == [
        CGPoint(x: 640, y: 480), CGPoint(x: 720, y: 567), CGPoint(x: 700, y: 600), CGPoint(x: 700, y: 600),
        CGPoint(x: 15, y: 12), CGPoint(x: 16, y: 12), CGPoint(x: 650, y: 590),
    ])
    #expect(mouse.events.map(\.delta) == [[0, 0], [80, 87], [-20, 33], [0, 0], [5, 2], [1, 0], [0, 0]])
}

/// On a busy Mac events arrive late, and a tool for the mouse can take some of them. macOS keeps the order of the
/// others. So the item stays in the hand until its release.
@Test("A drag goes on although its press and its moves arrive late or not at all",
      arguments: [.isLate(20), .isLate(400), .isHeldUp(400), .isTaken] as [FakeMouse.Fate])
func dragGoesOnAlthoughItsEventsAreLate(fate: FakeMouse.Fate) throws {
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    mouse.next(later: fate)
    let owner = try session.pickUp()
    for x in stride(from: 1_300.0, through: 1_200, by: -20) {
        #expect(try session.drag(.move(owner: owner, target: DesktopPoint(x: x, y: 50))).outcome == .moved(owner))
    }
    mouse.next()
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(mouse.types == [.leftMouseDown] + Array(repeating: .leftMouseDragged, count: 6) + [.leftMouseUp])
    #expect(!mouse.isDown(.primary))
    #expect(session.kernel.pointerButtonCleanupLedgerIsEmpty)
}

/// Some apps keep the pointer in one place while the person turns a knob, and read from each event how far it goes.
@Test("If the pointer does not follow the moves of a drag, only the first one waits for it, and each tells its way",
      arguments: [true, false])
func dragWithAFixedPointer(stepsBeginAtThePointer: Bool) {
    let place = DesktopPoint(x: 100, y: 100), mouse = FakeMouse(pointer: place)
    let output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    let start = mouse.nowNanoseconds
    mouse.pointerIsFixed = true
    for step in 1...6 {
        // Free Mode counts each step from the pointer. With the drag key, each step goes on from the one before.
        let goal = DesktopPoint(x: stepsBeginAtThePointer ? 110 : 100 + 10 * Double(step), y: 100)
        #expect(output.dragStep(.move(to: goal), owner, from: stepsBeginAtThePointer ? place : nil) == .posted)
    }
    #expect((50_000_000..<60_000_000).contains(mouse.nowNanoseconds - start))
    #expect(mouse.events.dropFirst().allSatisfy { $0.delta == [10, 0] })
    #expect(mouse.markers == [.init(point: DesktopPoint(x: 110, y: 100), button: .primary, clickState: 1)])

    // The app lets the pointer go. Then Arpino waits for it again, also when it comes back to this place.
    mouse.pointerIsFixed = false
    for start in [DesktopPoint(x: 300, y: 300), place] {
        let goal = DesktopPoint(x: start.x + 10, y: start.y)
        mouse.pointer = start
        mouse.next(.isLate(400))
        #expect(output.dragStep(.move(to: goal), owner) == .posted && mouse.pointer == goal)
    }
    #expect(output.dragStep(.buttonUp, owner) == .posted)
    #expect(mouse.events.last?.location == CGPoint(x: 110, y: 100))
}

/// The edge of a display can stop a drag, and the drag key can come back to the point where it was.
@Test("If a move goes nowhere, no app has to hold the pointer. The move after it is waited for")
func moveThatGoesNowhere() {
    let place = DesktopPoint(x: 100, y: 100), goal = DesktopPoint(x: 110, y: 100), mouse = FakeMouse(pointer: place)
    let output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    #expect(output.dragStep(.move(to: place), owner) == .posted)
    mouse.next(.isLate(20))
    #expect(output.dragStep(.move(to: goal), owner) == .posted && mouse.pointer == goal)
}

/// Nobody has waited for the last moves of such a drag.
@Test("A drag whose pointer does not follow ends at the pointer, or where its last move goes if that can still come",
      arguments: [true, false])
func endOfADragWithAFixedPointer(markerComes: Bool) {
    let place = DesktopPoint(x: 100, y: 100), mouse = FakeMouse(pointer: place)
    let output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.pointerIsFixed = true
    for x in [110.0, 120] { #expect(output.dragStep(.move(to: DesktopPoint(x: x, y: 100)), owner) == .posted) }
    mouse.markersArrive.value = markerComes
    #expect(output.dragStep(.buttonUp, owner) == .posted)
    #expect(mouse.events.last?.type == .leftMouseUp && mouse.events.last?.location.x == (markerComes ? 100 : 120))
    #expect(mouse.markers.last == .init(point: DesktopPoint(x: 120, y: 100), button: .primary, clickState: 1))
}

@Test("If the app has let the pointer go, the item drops where its last move goes, however the drag ends",
      arguments: [true, false], [.isLate(100), .isHeldUp(100)] as [FakeMouse.Fate])
func dropAfterAFixedPointer(needsRecovery: Bool, fate: FakeMouse.Fate) {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 100, y: 100))
    let output = pointerOutput(mouse), owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.pointerIsFixed = true
    #expect(output.dragStep(.move(to: DesktopPoint(x: 110, y: 100)), owner) == .posted)
    mouse.pointerIsFixed = false
    mouse.next(fate)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 120, y: 100)), owner) == .posted)
    let listeners = mouse.listeners.count
    let release = needsRecovery ? output.releaseDragForRecovery(owner: owner) : output.dragStep(.buttonUp, owner)
    #expect(release == .posted && !mouse.isDown(.primary))
    #expect(mouse.events.last?.location == CGPoint(x: 120, y: 100))
    // Recovery does not wait for a late move. It must let the button go at once.
    #expect(mouse.listeners.dropFirst(listeners).contains(.leftMouseDragged)
        == (fate == .isLate(100) && !needsRecovery))
}

/// An app takes it for one more step of the drag. With Option, a drag copies, and without Option it moves the item.
@Test("The marker behind a move of a drag is like that move, but it goes no further",
      arguments: [PointerButton.primary, .secondary])
func markerOfADrag(button: PointerButton) {
    let mouse = FakeMouse(), output = pointerOutput(mouse), goal = DesktopPoint(x: 700, y: 500)
    let owner = nativeDragOwner(button, modifiers: [.option])
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.next(.isLate(100))
    #expect(output.dragStep(.move(to: goal), owner) == .posted)
    #expect(mouse.markers == [.init(point: goal, button: button, clickState: 1, modifiers: [.option])])
    let move = mouse.events.last!
    #expect(move.delta != [0, 0] && mouse.delivered.suffix(2) == [move, PostedPointerEvent(
        move.type, at: move.location, buttonNumber: move.buttonNumber, clickState: move.clickState,
        flags: move.flags)])
}

/// What can end a drag while Arpino waits for one of its moves.
enum EndDuringAMove: CaseIterable, Sendable {
    case recovery, recoveryThatNobodySees, permission, displays
    /// Then the kernel ends the drag a moment later. The release that it asks for still counts.
    case protectedTyping
}

/// The marker would move the pointer, with the button down.
@Test("If a drag has ended while one of its moves is late, no marker follows", arguments: EndDuringAMove.allCases)
func noMarkerAfterTheEndOfADrag(end: EndDuringAMove) {
    let mouse = FakeMouse(), authority = ClickAuthority(), typingIsProtected = Locked(false)
    let output = pointerOutput(
        mouse, authority: { authority.output.value }, typingIsProtected: { typingIsProtected.value })
    let owner = nativeDragOwner()
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    mouse.next(.isLate(100))
    // macOS takes its time before it lets Arpino listen.
    mouse.beforeListening.once {
        switch end {
        case .recovery: #expect(output.releaseDragForRecovery(owner: owner) == .posted)
        case .recoveryThatNobodySees:
            mouse.next(.isTaken)
            #expect(output.releaseDragForRecovery(owner: owner) == .postedButUnconfirmed)
        case .permission: authority.lose(.permission)
        case .displays: authority.lose(.displays)
        case .protectedTyping: typingIsProtected.value = true
        }
    }
    #expect(output.dragStep(.move(to: DesktopPoint(x: 700, y: 500)), owner) == .postedButUnconfirmed)
    #expect(mouse.markers.allSatisfy { $0.button == nil })
    guard end == .protectedTyping else { return }
    #expect(output.releaseDragForRecovery(owner: owner) == .posted && !mouse.isDown(.primary))
}

@Test("A failed move and a recovery release leave nothing behind for the next drag")
func nextDragStartsFromItsOwnPoint() {
    let first = nativeDragOwner(), second = nativeDragOwner()
    let mouse = FakeMouse(pointer: DesktopPoint(x: 100, y: 100))
    let output = pointerOutput(mouse)

    #expect(output.dragStep(.buttonDown, first) == .posted)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 130, y: 90)), first) == .posted)
    mouse.permitsPlannedEvents.value = false
    #expect(output.dragStep(.move(to: DesktopPoint(x: 400, y: 400)), first) == .failedBeforePosting)
    mouse.permitsPlannedEvents.value = true
    // After a failed move only the release is left for this drag.
    #expect(output.dragStep(.move(to: DesktopPoint(x: 140, y: 95)), first) == .failedBeforePosting)
    mouse.pointer = DesktopPoint(x: 135, y: 92)
    #expect(output.releaseDragForRecovery(owner: first) == .posted)
    mouse.pointer = DesktopPoint(x: 300, y: 200)
    #expect(output.dragStep(.buttonDown, second) == .posted)
    #expect(output.dragStep(.move(to: DesktopPoint(x: 290, y: 215)), second) == .posted)
    #expect(output.dragStep(.buttonUp, second) == .posted)

    #expect(mouse.types == [.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                            .leftMouseDown, .leftMouseDragged, .leftMouseUp])
    #expect(mouse.events.map(\.delta) == [[0, 0], [30, -10], [0, 0], [0, 0], [-10, 15], [0, 0]])
    #expect(mouse.events[2].location == CGPoint(x: 135, y: 92))
}

@Test("A drag cannot start without permission, for an old request, or where the pointer cannot be read")
func dragCannotStartWithoutPermissionOrAPointerItCanRead() {
    func expectNoStart(authority: MacPointerOutputAuthority = readyPointerAuthority,
                       request: PointerEffectRequest = nativePointerRequest(),
                       pointer: DesktopPoint? = nativePointerTarget,
                       sourceLocation: SourceLocation = #_sourceLocation) {
        let mouse = FakeMouse(pointer: pointer)
        let output = pointerOutput(mouse, authority: { authority })
        #expect(output.dragStep(.buttonDown, nativeDragOwner(request: request)) == .failedBeforePosting,
                sourceLocation: sourceLocation)
        #expect(mouse.events.isEmpty, sourceLocation: sourceLocation)
    }
    expectNoStart(authority: pointerAuthority(isOpen: false))
    expectNoStart(authority: pointerAuthority(hasPermission: false))
    expectNoStart(authority: pointerAuthority(capabilityGeneration: 18))
    expectNoStart(request: nativePointerRequest(displayGeneration: 12))
    expectNoStart(pointer: nil)
    expectNoStart(pointer: DesktopPoint(x: .nan, y: 1))
    expectNoStart(pointer: DesktopPoint(x: -100_000, y: 1))
}

@Test("Only the owner of a drag can move or end it, and no click can touch it")
func onlyTheOwnerOfADragCanMoveOrEndIt() {
    let owner = nativeDragOwner(), other = nativeDragOwner()
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    #expect(output.dragStep(.buttonDown, owner) == .posted)
    for primitive: PointerDragPrimitive in [.buttonDown, .move(to: nativePointerTarget), .buttonUp] {
        #expect(output.dragStep(primitive, other) == .failedBeforePosting)
    }
    // The display ends at x = 1440.
    for target in [DesktopPoint(x: .infinity, y: 1), DesktopPoint(x: -100_000, y: 1), DesktopPoint(x: 1_440, y: 100)] {
        #expect(output.dragStep(.move(to: target), owner) == .failedBeforePosting)
    }
    let click = nativePointerRequest()
    #expect(output.begin(click) == .unavailable)
    #expect(output.step(.buttonUp(.primary)) == .failedBeforePosting)
    #expect(output.step(.move(to: nativePointerTarget)) == .failedBeforePosting)
    #expect(output.releaseForRecovery(.primary, expectedOwner: click) == .failedBeforePosting)
    #expect(output.releaseDragForRecovery(owner: other) == .failedBeforePosting)
    output.finish(effectID: click.effectID)

    #expect(output.isAvailable)
    #expect(output.dragStep(.buttonUp, owner) == .posted)
    #expect(output.dragStep(.buttonDown, other) == .posted)
    // The first owner's button is up. Its late calls leave the new drag alone.
    #expect(output.releaseDragForRecovery(owner: owner) == .posted)
    #expect(output.dragStep(.buttonUp, owner) == .failedBeforePosting)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp, .leftMouseDown])
    #expect(output.dragStep(.buttonUp, other) == .posted)
}

@Test("A drag from press to release leaves no button held")
func dragFromPressToReleaseLeavesNothingHeld() throws {
    let mouse = FakeMouse()
    let session = try KernelSession(output: pointerOutput(mouse))
    let owner = try session.pickUp()
    #expect(!session.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(try session.drag(.move(owner: owner, target: nativePointerTarget)).outcome == .moved(owner))
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(session.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.types == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
}
