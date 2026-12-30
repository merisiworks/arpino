import Carbon.HIToolbox
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// The safety kernel together with everything that the app gives it: the permissions, the pointer output, the keyboard,
// the watch over the mouse and the pace of the safety checks. The parts have tests of their own; these tests show that
// the parts are connected.

@Test("While Pointer Actions is on, the app's kernel clicks, and scrolls in Free Mode")
func appKernelClicksAndScrolls() throws {
    let clicking = AppKernel()
    let click = try clicking.session(freeMode: false).perform(.moveAndClick(target: nativePointerTarget))
    #expect(click.outcome == .committed)
    #expect(clicking.mouse.types == clickEventTypes(1))

    let scrolling = AppKernel()
    let scroll = try scrolling.session().perform(.scrollOnly(PointerPixelScrollDelta(horizontal: 3, vertical: 0)),
                                                 completionPolicy: .continueFreeModeSession)
    #expect(scroll.outcome == .committed)
    #expect(scrolling.mouse.types == [.scrollWheel])
}

@Test("While Pointer Actions is off, the app's kernel posts nothing", arguments: [false, true])
func appKernelPostsNothingWhilePointerActionsAreOff(wereOnBefore: Bool) throws {
    let app = AppKernel(pointerActionsAreOn: false)
    if wereOnBefore {
        app.pointerActions.switchOn()
        app.pointerActions.switchOff()
        app.pointerActions.update(displaySnapshot: DisplaySnapshot.oneDisplay, capabilityGeneration: 17,
                                  hasPermission: true)
    }
    #expect(!app.pointerActions.outputIsOpen)

    let answer = try app.session(freeMode: false).perform(.moveAndClick(target: nativePointerTarget))
    #expect(answer.outcome == .rejected(.capabilityUnavailable))
    #expect(app.mouse.events.isEmpty)
}

@Test("The kernel reads the keyboard itself: no session opens during secure typing, and a key that is up moves nothing")
func appKernelReadsTheKeyboard() throws {
    let app = AppKernel()
    app.secureTypingIsOn.value = true
    #expect(throws: SessionRefused.self) { try app.session() }
    app.secureTypingIsOn.value = false
    let session = try app.session()

    _ = app.kernel.observeInput(KeyEvent(physicalKey: "D", phase: .down))
    for isHeld in [true, false] {
        app.heldKeys.value = isHeld ? ["D"] : []
        guard case .authorized(let move) = app.kernel.heldInputAuthorization(
            for: session.token, owner: nil, motion: HeldContributions(directions: [.right])) else {
            Issue.record("The kernel has seen D go down, and not up")
            return
        }
        move.probe()
        #expect(move.admits() == isHeld)
    }
}

/// The tests never ask macOS which keys the person holds who runs them.
@Test("The parts of the app ask macOS whether typing is protected now")
func appPartsAskAboutSecureTyping() {
    #expect(MacPointerOutputParts.production.secureTypingIsOn() == IsSecureEventInputEnabled())
}

@Test("The app's kernel sets the pace of the safety checks: full while a session is open")
func appKernelSetsThePace() throws {
    let pace = MacSafetyPace()
    let app = AppKernel(pace: pace)
    #expect(!pace.isEngaged)
    _ = try app.session()
    #expect(pace.isEngaged)
    app.kernel.forceFailOpen()
    #expect(!pace.isEngaged)
}

@Test("While Pointer Actions is off, Free Mode opens, but its keys do nothing")
func freeModeWhilePointerActionsAreOff() {
    let app = AppKernel(pointerActionsAreOn: false)
    let runtime = AppRuntime(
        safetyKernel: app.kernel, overlayPresenter: RecordingOverlayPresenter(),
        pointerLocation: { nativePointerTarget })
    defer { runtime.setPaused(true) }
    runtime.start(environment: .ready.with(\.capability, app.capability))
    func press(_ key: String, modifiers: Set<KeyModifier> = []) {
        #expect(runtime.handleKey(KeyEvent(physicalKey: key, phase: .down, modifiers: modifiers)) == .consume)
        #expect(runtime.handleKey(KeyEvent(physicalKey: key, phase: .up)) == .consume)
    }
    press("Space", modifiers: [.command, .shift])
    press("M")
    for key in ["D", "Slash", "Space"] { press(key) }
    Thread.sleep(forTimeInterval: 0.05)
    #expect(runtime.snapshot.phase == .modeOpen)
    #expect(app.mouse.events.isEmpty)
}

// MARK: - Clicks

@Test("In Free Mode each click key clicks again and again, without a new activation",
      arguments: zip(["Space", "R", "E", "Q", "F"], fiveNativeButtonCases))
func freeModeKeyClicksAgainAndAgain(
    key: String, mapping: (PointerButton, CGEventType, CGEventType, Int64)
) throws {
    let (_, down, up, buttonNumber) = mapping
    let pointer = DesktopPoint(x: 100, y: 100)
    let app = AppKernel(pointer: pointer)
    let runtime = AppRuntime(
        safetyKernel: app.kernel, overlayPresenter: RecordingOverlayPresenter(), pointerLocation: { pointer },
        nowNanoseconds: { app.clock.value })
    defer { runtime.setPaused(true) }
    runtime.start(environment: .ready.with(\.capability, app.capability))
    func send(_ key: String, _ phase: KeyPhase, modifiers: Set<KeyModifier> = []) {
        app.heldKeys.update { if phase == .down { $0.insert(key) } else { $0.remove(key) } }
        #expect(runtime.handleKey(KeyEvent(
            physicalKey: key, phase: phase, modifiers: modifiers)) == .consume)
    }
    send("Space", .down, modifiers: [.command, .shift])
    send("Space", .up)
    send("M", .down)
    send("M", .up)

    for clicks in 1...2 {
        let frame = try #require(runtime.snapshot.visiblyPresentedGeneration)
        send(key, .down)
        try #require(eventually { app.mouse.events.count == 2 * clicks - 1 })
        send(key, .up)
        try #require(eventually {
            app.mouse.events.count == 2 * clicks && app.kernel.pointerButtonCleanupLedgerIsEmpty
                && runtime.snapshot.visiblyPresentedGeneration != frame
        })
        #expect(runtime.snapshot.phase == .modeOpen)
    }
    #expect(app.mouse.types == [down, up, down, up])
    #expect(app.mouse.events.allSatisfy { $0.buttonNumber == buttonNumber })
}

@Test("When Pointer Actions is turned off during a triple click, the button is let go and no other press follows",
      arguments: fiveNativeButtonCases, [1, 2])
func clickEndsWhenPointerActionsAreTurnedOff(
    mapping: (PointerButton, CGEventType, CGEventType, Int64), press: Int
) throws {
    let (button, down, up, _) = mapping
    let app = AppKernel()
    let session = try app.session()
    // After the move, each press and each release counts as one event.
    app.mouse.afterPosting.once(atPass: 2 * press) { app.pointerActions.switchOff() }

    let answer = try session.perform(.moveAndClick(target: nativePointerTarget, button: button, count: .three))
    #expect(answer.outcome == .failedAndCleaned)
    #expect(answer.presses == press)
    #expect(app.mouse.types == clickEventTypes(press, down: down, up: up))
    #expect(app.mouse.events.map(\.clickState) == (press == 1 ? [0, 1, 1] : [0, 1, 1, 2, 1]))
    #expect(app.kernel.pointerButtonCleanupLedgerIsEmpty)

    #expect(throws: SessionRefused.self) {
        try session.perform(.moveAndClick(target: nativePointerTarget, button: button))
    }
    #expect(app.mouse.events.count == 1 + 2 * press)
}

// MARK: - Drags

@Test("The app's kernel drags with every button", arguments: fiveNativeButtonCases)
func appKernelDragsWithEveryButton(mapping: (PointerButton, CGEventType, CGEventType, Int64)) throws {
    let (button, down, up, _) = mapping
    let app = AppKernel()
    let session = try app.session()
    let owner = try session.pickUp(button)
    #expect(!app.kernel.pointerButtonCleanupLedgerIsEmpty)
    for x in [500.0, 501] {
        #expect(try session.drag(.move(owner: owner, target: DesktopPoint(x: x, y: 50))).outcome == .moved(owner))
    }
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    #expect(app.mouse.types == [down, draggedEventType(button), draggedEventType(button), up])
    #expect(app.kernel.pointerButtonCleanupLedgerIsEmpty)
}

/// What ends a held drag from outside.
enum DragEnd: CaseIterable, Sendable {
    case pointerActionsAreTurnedOff
    /// The app reports that it may not post any more.
    case environmentWithoutPermission
    /// A check of the Accessibility switch finds it off.
    case accessibilityIsOff
    /// The app's runtime has shown no sign of life for too long.
    case heartbeatIsLate
    case failOpen
    /// The person moves the mouse.
    case mouseMovement
}

private extension KernelSession {
    /// Holds an item that has moved already.
    func pickUpAndMove() throws -> PointerDragOwner {
        let owner = try pickUp()
        #expect(try drag(.move(owner: owner, target: DesktopPoint(x: 500, y: 40))).outcome == .moved(owner))
        return owner
    }
}

@Test("Whatever ends a held drag, its button is let go once and the drag does not go on", arguments: DragEnd.allCases)
func endedDragIsLetGoOnce(end: DragEnd) throws {
    let app = AppKernel()
    let session = try app.session()
    let owner = try session.pickUpAndMove()
    let endedDrag = [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseUp]
    switch end {
    case .pointerActionsAreTurnedOff: app.pointerActions.switchOff()
    case .environmentWithoutPermission:
        app.pointerActions.update(displaySnapshot: DisplaySnapshot.oneDisplay, capabilityGeneration: 17,
                                  hasPermission: false)
    case .accessibilityIsOff:
        app.macPermission.answer.value = .missing
        app.permissions.refresh()
    case .heartbeatIsLate:
        app.clock.update { $0 += SafetyKernel.heartbeatLimitNanoseconds }
        #expect(app.kernel.runtimeHeartbeatWatchdogTick() == .tripped)
    case .failOpen: app.kernel.forceFailOpen()
    case .mouseMovement: app.mouseMonitors.pointerMoves()
    }

    let move = try session.drag(.move(owner: owner, target: DesktopPoint(x: 500, y: 50)))
    #expect(move.outcome != .moved(owner))
    #expect(app.everyButtonIsUp())
    #expect(app.mouse.types == endedDrag)

    // Nothing that comes later changes that.
    app.mouseMonitors.pointerMoves()
    app.kernel.forceFailOpen()
    #expect(try session.drag(.release(owner: owner)).outcome == .rejected(.invalidRequest))
    #expect(app.everyButtonIsUp())
    #expect(app.mouse.types == endedDrag)
}

/// The marker after a late move has the button in it, so it would go on with the drag.
@Test("If a password field gets the keyboard while a move of a drag is late, the app's output posts no marker")
func passwordFieldDuringALateMove() throws {
    let app = AppKernel(), session = try app.session(), owner = try session.pickUp()
    app.mouse.next(.isLate(100))
    app.mouse.beforeListening.once { app.secureTypingIsOn.value = true }
    #expect(try session.drag(.move(owner: owner, target: DesktopPoint(x: 500, y: 40))).outcome != .moved(owner))
    #expect(app.mouse.markers.allSatisfy { $0.button == nil })
    #expect(app.everyButtonIsUp() && !app.mouse.isDown(.primary))
}

@Test("When the person moves the mouse, the drag's button is let go at once, and the runtime hears which drag it was")
func mouseMovementLetsTheButtonGo() throws {
    let app = AppKernel()
    let session = try app.session()
    let taken = Collector<PointerDragOwner>()
    app.kernel.setMouseTakeoverObserver { taken.append($0) }
    let owner = try session.pickUpAndMove()

    app.mouseMonitors.pointerMoves()
    #expect(try taken.first() == owner)
    #expect(app.everyButtonIsUp())
    app.mouseMonitors.pointerMoves()
    #expect(taken.values == [owner])
    #expect(app.mouse.types == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
}

@Test("Arpino watches the mouse only while it moves an item, and its own movements end nothing")
func mouseIsWatchedOnlyWhileAnItemMoves() throws {
    let app = AppKernel()
    let session = try app.session()
    for _ in 1...2 {
        #expect(app.mouseMonitors.count == 0)
        let owner = try session.pickUp()
        #expect(app.mouseMonitors.count == 0, "A held button key alone is no reason to watch")
        for x in [500.0, 510] {
            #expect(try session.drag(.move(owner: owner, target: DesktopPoint(x: x, y: 50))).outcome == .moved(owner))
            #expect(app.mouseMonitors.count == 1)
        }
        app.mouseMonitors.pointerMoves(isFromArpino: true)
        #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
    }
    #expect(app.mouseMonitors.count == 0)
    let drag = [CGEventType.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp]
    #expect(app.mouse.types == drag + drag)
}

@Test("When the mode ends while a drag's press is on its way, the press is let go once and no drag starts")
func endOfTheModeDuringAPressLetsTheButtonGo() throws {
    let app = AppKernel()
    let session = try app.session()
    let posting = PausePoint()
    defer { posting.resume() }
    app.mouse.beforePosting.once { posting.stop() }
    let press = session.send(session.request(.begin(button: .primary)))
    try #require(posting.waitUntilReached())

    app.kernel.forceFailOpen()
    #expect(app.kernel.pointerButtonCleanupLedgerIsEmpty)
    let next = try session.drag(.begin(button: .primary))
    #expect(next.outcome.heldOwner == nil)
    #expect(press.values.isEmpty)
    #expect(app.mouse.events.isEmpty)

    posting.resume()
    #expect(try press.first().outcome == .failedAndCleaned)
    #expect(app.everyButtonIsUp())
    #expect(try session.drag(.begin(button: .primary)).outcome.heldOwner == nil)
    #expect(app.mouse.types == [.leftMouseDown, .leftMouseUp])
}

/// Another program takes every release, so macOS goes on to show the button as down. This is as bad as it gets, and
/// still there is a way out.
@Test("While a drag's button stays down, each opening shortcut tries to release it, until a release arrives")
func dragStaysUncertainUntilAReleaseArrives() throws {
    let app = AppKernel()
    let session = try app.session()
    _ = try session.pickUp()
    app.mouse.next(later: .isTaken)
    app.kernel.forceFailOpen()
    #expect(!app.everyButtonIsUp())

    for arrives in [false, false, true] {
        if arrives { app.mouse.next() }
        let before = app.mouse.events.count
        #expect(throws: SessionRefused.self) { try session.reopen() }
        #expect(app.everyButtonIsUp() == arrives)
        #expect(app.mouse.types.dropFirst(before) == Array(repeating: .leftMouseUp, count: arrives ? 1 : 3)[...])
    }

    try session.reopen()
    let owner = try session.pickUp()
    #expect(try session.drag(.release(owner: owner)).outcome == .released(owner))
}
