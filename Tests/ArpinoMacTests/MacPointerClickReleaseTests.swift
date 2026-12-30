import AppKit
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// A pressed button is always let go: when a click breaks off, when its release does not arrive, and when Arpino quits.

@Test("A click that breaks off right before its release still lets the button go",
      arguments: [LostAuthority.session, .permission, .capabilityGeneration, .displays])
func clickThatBreaksOffAtItsReleaseStillLetsTheButtonGo(lost: LostAuthority) throws {
    let mouse = FakeMouse()
    let authority = ClickAuthority()
    let click = try ArmedPointerEffect(output: pointerOutput(mouse, authority: { authority.output.value }))
    authority.kernel.value = click.kernel
    // The third question is about the release.
    mouse.duringQuestion.once(atPass: 3) { authority.lose(lost) }
    mouse.beforeRecovery.once {}

    #expect(try click.perform() == click.brokenOffAndCleaned())

    #expect(mouse.types == clickEventTypes(1))
    #expect(mouse.beforeRecovery.runs == 1)
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
}

@Test("The button of a click is let go where the pointer is now, again and again until it is up",
      arguments: fiveNativeButtonCases)
func clickIsReleasedWhereThePointerIsUntilItIsUp(mapping: (PointerButton, CGEventType, CGEventType, Int64)) {
    let (button, down, up, number) = mapping
    let wrongButton: PointerButton = button == .primary ? .secondary : .primary
    let authority = Locked(readyPointerAuthority)
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { authority.value })
    let plan = PointerEffectPlan.moveAndClick(target: nativePointerTarget, button: button)
    let owner = nativePointerRequest(plan: plan), other = nativePointerRequest(effectID: "other", plan: plan)
    let submissions = Locked(0)
    #expect(output.begin(owner) == .ready)
    #expect(output.step(.move(to: nativePointerTarget)) == .posted)
    #expect(output.step(.buttonDown(wrongButton)) { submissions.increment() } == .failedBeforePosting)
    #expect(submissions.value == 0)
    #expect(output.step(.buttonDown(button)) { submissions.increment() } == .posted)
    #expect(submissions.value == 1)
    authority.value = pointerAuthority(hasPermission: false)
    #expect(output.step(.buttonUp(button)) { submissions.increment() } == .failedBeforePosting)
    #expect(submissions.value == 1)
    output.finish(effectID: owner.effectID)

    // Only this click's own button can be let go.
    #expect(output.releaseForRecovery(button, expectedOwner: other) == .failedBeforePosting)
    #expect(output.releaseForRecovery(wrongButton, expectedOwner: owner) == .failedBeforePosting)
    mouse.pointer = DesktopPoint(x: -20, y: 30)
    mouse.permitsRecovery.value = false
    #expect(output.releaseForRecovery(button, expectedOwner: owner) == .failedBeforePosting)
    #expect(mouse.events.count == 2)
    mouse.permitsRecovery.value = true
    mouse.next(.isTaken)
    #expect(output.releaseForRecovery(button, expectedOwner: owner) == .postedButUnconfirmed)
    authority.value = readyPointerAuthority
    #expect(output.begin(other) == .unavailable)
    #expect(output.releaseForRecovery(button, expectedOwner: owner) == .posted)
    #expect(output.releaseForRecovery(button, expectedOwner: owner) == .failedBeforePosting)
    #expect(output.begin(other) == .ready)

    let release = PostedPointerEvent(up, at: CGPoint(x: -20, y: 30), buttonNumber: number, clickState: 1)
    #expect(mouse.events == [
        PostedPointerEvent(.mouseMoved, at: postedPointerTarget),
        PostedPointerEvent(down, at: postedPointerTarget, buttonNumber: number, clickState: 1),
        release, release,
    ])
}

@Test("Cancelling lets a click's button go while Arpino still waits for its press",
      arguments: fiveNativeButtonCases, [false, true])
func cancellingReleasesAClickThatWaitsForItsPress(
    mapping: (PointerButton, CGEventType, CGEventType, Int64), pressIsTaken: Bool
) throws {
    let (button, down, up, number) = mapping
    let press = PausePoint()
    defer { press.resume() }
    let mouse = FakeMouse()
    mouse.next(.arrives, pressIsTaken ? .isTaken : .arrives)
    mouse.duringWaitForButton.once { press.stop() }
    let click = try ArmedPointerEffect(output: pointerOutput(mouse),
                                       plan: .moveAndClick(target: nativePointerTarget, button: button))
    let answers = click.start()
    try #require(press.waitUntilReached())
    #expect(!click.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(answers.values.isEmpty)

    click.kernel.forceFailOpen()
    click.kernel.drainPointerCleanupForTests()
    #expect(mouse.types == [.mouseMoved, down, up])
    #expect(mouse.events.dropFirst().allSatisfy { $0.buttonNumber == number })

    press.resume()
    #expect(try answers.first() == click.brokenOffAndCleaned())
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.types == [.mouseMoved, down, up])
}

/// A press takes the pointer along. So as long as it has not come, the place of the pointer says nothing about it.
@Test("If nobody has seen the press, its button is let go at the place of the press")
func releaseOfAPressThatNobodyHasSeen() throws {
    let mouse = FakeMouse()
    mouse.next(.arrives, .isLate(100))
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    // The first look at the button is for the press.
    mouse.duringWaitForButton.once { [kernel = click.kernel] in
        mouse.pointer = DesktopPoint(x: 500, y: 400)
        kernel.forceFailOpen()
    }
    #expect(try click.perform() == click.brokenOffAndCleaned())
    click.kernel.drainPointerCleanupForTests()
    let releases = mouse.events.filter { $0.type == .leftMouseUp }
    #expect(!releases.isEmpty && releases.allSatisfy { $0.location == postedPointerTarget })
}

/// The person sees no button that stays down, and Arpino does not say that all is well while one is.
private func expectUpForGood(
    _ mouse: FakeMouse, _ kernel: SafetyKernel, sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty, sourceLocation: sourceLocation)
    #expect((0..<1_000).allSatisfy { _ in
        mouse.wait(milliseconds: 1)
        return PointerButton.allCases.allSatisfy { !mouse.isDown($0) }
    }, sourceLocation: sourceLocation)
}

/// macOS can still show the time before the press. An up button is no release then.
@Test("A click counts as done only when its button is up again, however late its press is",
      arguments: [100, 570, 700] as [UInt64], [.arrives, .isLate(150), .isTaken] as [FakeMouse.Fate])
func releaseAfterALatePress(press: UInt64, release: FakeMouse.Fate) throws {
    let mouse = FakeMouse()
    mouse.next(.arrives, .isLate(press), release)
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    let answer = try click.perform()
    expectUpForGood(mouse, click.kernel)
    // Arpino waits 50 ms for the press and 550 ms for the release. A release that is not there by then is sent once
    // more.
    let isTaken = release == .isTaken
    let isDone = !isTaken && press < 600
    #expect(answer.outcome == (isDone ? .committed : .failedAndCleaned))
    #expect(mouse.types == clickEventTypes(1) + (isDone ? [] : [.leftMouseUp]))
    #expect(try click.kernel.shutDown() == .safeToTerminate)
}

@Test("If a click is cancelled while its press is still on its way, the button comes up only after the press",
      arguments: [.arrives, .isLate(150), .isTaken] as [FakeMouse.Fate])
func cancelledBeforeALatePress(release: FakeMouse.Fate) throws {
    let mouse = FakeMouse()
    mouse.next(.arrives, .isLate(12), release)
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    // The first look at the button is for the press.
    mouse.duringWaitForButton.once { [kernel = click.kernel] in kernel.forceFailOpen() }
    #expect(try click.perform() == click.brokenOffAndCleaned())
    #expect(try click.kernel.shutDown() == .safeToTerminate)
    expectUpForGood(mouse, click.kernel)
}

@Test("The click that ends Free Mode is released where it was pressed, but its recovery release goes to the pointer",
      arguments: [false, true])
func freeModeClickIsReleasedWhereItWasPressed(needsRecovery: Bool) throws {
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { twoDisplayPointerAuthority })
    let request = clickThatEndsFreeMode
    try #require(output.begin(request) == .ready)
    try #require(output.step(.buttonDown(.primary)) == .posted)
    let elsewhere = DesktopPoint(x: -120, y: 40)
    mouse.pointer = elsewhere
    if needsRecovery {
        #expect(output.step(.buttonUp(.primary), isWanted: { false }) == .failedBeforePosting)
        output.finish(effectID: request.effectID)
        let other = nativePointerRequest(plan: .click(at: elsewhere))
        #expect(output.releaseForRecovery(.primary, expectedOwner: other) == .failedBeforePosting)
        #expect(output.releaseForRecovery(.primary, expectedOwner: request) == .posted)
    } else {
        #expect(output.isAvailable)
        #expect(output.step(.buttonUp(.primary)) == .posted)
        output.finish(effectID: request.effectID)
    }
    #expect(output.releaseForRecovery(.primary, expectedOwner: request) == .failedBeforePosting)
    #expect(mouse.types == [.leftMouseDown, .leftMouseUp])
    #expect(mouse.events.map(\.location)
        == [postedPointerTarget, needsRecovery ? CGPoint(x: -120, y: 40) : postedPointerTarget])
}

/// The place matters less than the button. While it is down, the person cannot click.
@Test("A click's held button is let go as soon as macOS allows it, also if nobody can say where the pointer is",
      arguments: [DesktopPoint(x: 700, y: 350), nil])
func heldButtonIsReleasedAsSoonAsMacOSAllowsIt(pointer: DesktopPoint?) {
    let mouse = FakeMouse(), authority = Locked(readyPointerAuthority)
    let output = pointerOutput(mouse, authority: { authority.value })
    let request = nativePointerRequest()
    #expect(output.begin(request) == .ready)
    #expect(output.step(.move(to: nativePointerTarget)) == .posted)
    #expect(output.step(.buttonDown(.primary)) == .posted)

    authority.value = pointerAuthority(hasPermission: false)
    #expect(!output.isAvailable)
    mouse.pointer = pointer
    mouse.permitsRecovery.value = false
    #expect(output.releaseForRecovery(.primary, expectedOwner: request) == .failedBeforePosting)
    mouse.permitsRecovery.value = true
    #expect(output.releaseForRecovery(.primary, expectedOwner: request) == .posted)
    #expect(mouse.types == clickEventTypes(1))
    #expect(mouse.events.last?.location == (pointer == nil ? postedPointerTarget : CGPoint(x: 700, y: 350)))
}

@Test("The next click waits until the recovery release of the last one has arrived")
func nextClickWaitsForTheRecoveryRelease() throws {
    let waiting = PausePoint()
    defer { waiting.resume() }
    let mouse = FakeMouse()
    let output = pointerOutput(mouse)
    let first = nativePointerRequest(effectID: "first"), next = nativePointerRequest(effectID: "next")
    #expect(output.begin(first) == .ready)
    #expect(output.step(.move(to: nativePointerTarget)) == .posted)
    #expect(output.step(.buttonDown(.primary)) == .posted)
    mouse.duringWaitForButton.once { waiting.stop() }
    let release = onAnotherThread { output.releaseForRecovery(.primary, expectedOwner: first) }
    try #require(waiting.waitUntilReached())

    output.finish(effectID: first.effectID)
    #expect(output.begin(next) == .unavailable)
    waiting.resume()
    #expect(try release.first() == .posted)
    #expect(output.begin(next) == .ready)
}

/// What can go wrong while the button of a click is down.
enum LossDuringClick: CaseIterable, Sendable {
    /// The displays change, and the app stops everything.
    case displays
    /// Arpino may not post any more.
    case permission
    /// The kernel itself learns that Arpino may not post any more.
    case permissionOfTheKernel
    /// The app's runtime has shown no sign of life for too long.
    case heartbeat
    /// The tap that brings the keys has ended.
    case inputStream
}

@Test("Whatever goes wrong while a click's button is down, the button is let go once, where the pointer is",
      arguments: LossDuringClick.allCases)
func heldClickIsReleasedOnceWhateverGoesWrong(loss: LossDuringClick) throws {
    let clock = Locked<UInt64>(0)
    let authority = ClickAuthority()
    let hasPermission = Locked(true)
    let mouse = FakeMouse()
    let click = try ArmedPointerEffect(output: pointerOutput(mouse, authority: { authority.output.value }),
                                       clock: clock, hasPermission: { hasPermission.value })
    let kernel = click.kernel
    authority.kernel.value = kernel
    // The first look at the button is for the press.
    mouse.duringWaitForButton.once { [kernel] in
        mouse.pointer = DesktopPoint(x: 500, y: 400)
        switch loss {
        case .displays:
            authority.lose(.displays)
            kernel.forceFailOpen()
        case .permission:
            authority.lose(.permission)
        case .permissionOfTheKernel:
            hasPermission.value = false
            kernel.permissionDidRefresh()
        case .heartbeat:
            clock.update { $0 += SafetyKernel.heartbeatLimitNanoseconds }
            #expect(kernel.runtimeHeartbeatWatchdogTick() == .tripped)
        case .inputStream:
            kernel.inputStreamDisconnected()
        }
    }

    #expect(try click.perform() == click.brokenOffAndCleaned())

    #expect(mouse.types == clickEventTypes(1))
    #expect(mouse.events.last?.location == CGPoint(x: 500, y: 400))
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(kernel.runtimeHeartbeatWatchdogTick() == (loss == .heartbeat ? .tripped : .inactive))
    #expect(kernel.renewRuntimeHeartbeat() == (loss != .heartbeat))
    #expect(try kernel.shutDown() == .safeToTerminate)
    #expect(mouse.types == clickEventTypes(1))
}

@Test("After a permission was lost during a click, the next click works as soon as the permission is back")
func nextClickWorksAfterALostPermission() throws {
    let authority = Locked(readyPointerAuthority)
    let mouse = FakeMouse()
    // The second event is the press.
    mouse.afterPosting.once(atPass: 2) { authority.value = pointerAuthority(hasPermission: false) }
    let output = pointerOutput(mouse, authority: { authority.value })
    let click = try ArmedPointerEffect(output: output)
    #expect(try click.perform() == click.brokenOffAndCleaned())
    #expect(mouse.types == clickEventTypes(1))

    _ = try click.kernel.open(.grid)
    #expect(output.begin(click.request) == .unavailable)
    authority.value = readyPointerAuthority
    #expect(output.perform(click.request) == [.posted, .posted, .posted])
}

@Test("Quitting sends a release that has not arrived again, and only then says that it is safe to quit")
func quittingRepeatsALostRelease() throws {
    let mouse = FakeMouse()
    mouse.next(.arrives, .arrives, later: .isTaken)
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    let answers = click.start()

    // The kernel tries three times more. Then it says that it does not know, and the button still counts as held.
    let answer = try answers.first()
    #expect(answer.outcome == .cleanupUncertain)
    #expect(answer.presses == 1)
    #expect(!click.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(mouse.count(of: .leftMouseUp) == 4)

    mouse.next()
    mouse.pointer = DesktopPoint(x: 600, y: 450)
    #expect(try click.kernel.shutDown() == .safeToTerminate)
    #expect(answers.values.count == 1)
    #expect(!mouse.isDown(.primary))
    #expect(mouse.events.last?.location == CGPoint(x: 600, y: 450))
}

@Test("A click that is cancelled while its release is on its way does not count as done", arguments: [false, true])
func clickCancelledDuringItsReleaseDoesNotCountAsDone(releaseIsTaken: Bool) throws {
    let release = PausePoint()
    defer { release.resume() }
    let mouse = FakeMouse()
    mouse.next(.arrives, .arrives, releaseIsTaken ? .isTaken : .arrives)
    // The first look at the button is for the press, and the second one for the release.
    mouse.duringWaitForButton.once(atPass: 2) { release.stop() }
    let click = try ArmedPointerEffect(output: pointerOutput(mouse))
    let answers = click.start()
    try #require(release.waitUntilReached())

    click.kernel.forceFailOpen()
    click.kernel.drainPointerCleanupForTests()
    // The release is posted. While Arpino waits for it, nobody posts a second one.
    #expect(mouse.types == clickEventTypes(1))
    release.resume()

    #expect(try answers.first() == click.brokenOffAndCleaned())
    click.kernel.drainPointerCleanupForTests()
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
    // Only a release that never came is sent once more.
    #expect(mouse.types == clickEventTypes(1) + (releaseIsTaken ? [.leftMouseUp] : []))
    #expect(try click.kernel.shutDown() == .safeToTerminate)
}

/// A single click at its release, and a double click at its first and at its second release.
private let clicksAndReleases: [(PointerClickCount, Int)] = [(.one, 1), (.two, 1), (.two, 2)]

/// The release has arrived, but the kernel has not noted it yet. At that moment the person quits or enters a password
/// field.
@Test("Cancelling a click right after its release has arrived posts nothing more",
      arguments: [false, true], clicksAndReleases)
func cancellingAfterAnArrivedReleasePostsNothingMore(quits: Bool, moment: (PointerClickCount, Int)) throws {
    let (clicks, release) = moment
    let mouse = FakeMouse()
    let click = try ArmedPointerEffect(output: pointerOutput(mouse),
                                       plan: .moveAndClick(target: nativePointerTarget, count: clicks))
    let kernel = click.kernel
    let hasArrived = PausePoint()
    defer { hasArrived.resume() }
    let releases = Locked(0)
    kernel.onPlannedPrimitiveResultForTests { primitive, result in
        guard case .buttonUp = primitive else { return }
        releases.increment()
        guard releases.value == release else { return }
        #expect(result == .posted)
        hasArrived.stop()
    }
    let answers = click.start()
    try #require(hasArrived.waitUntilReached())
    #expect(!kernel.pointerButtonCleanupLedgerIsEmpty)

    let shutdown = Collector<SafetyKernelShutdownResult>()
    if quits {
        kernel.prepareForShutdown { shutdown.append($0) }
    } else {
        kernel.forceFailOpen()
    }
    // The clean-up that this started has run, and found nothing to release.
    kernel.drainPointerCleanupForTests()
    hasArrived.resume()

    #expect(try answers.first() == click.brokenOffAndCleaned(presses: release))
    kernel.drainPointerCleanupForTests()
    #expect(kernel.pointerButtonCleanupLedgerIsEmpty)
    if !quits { kernel.prepareForShutdown { shutdown.append($0) } }
    #expect(try shutdown.first() == .safeToTerminate)
    // No second release, and no second press of a double click.
    #expect(mouse.types == clickEventTypes(release))
}

/// The kernel has agreed to the click's release. Now protected typing cancels the click, and the recovery release is
/// posted and arrives. When the click's own release goes on, the button is up, and a second release at the old point
/// could end something that the person has begun.
@Test("A click posts no release after a recovery release has arrived", arguments: clicksAndReleases)
func clickDoesNotReleaseWhatRecoveryHasReleased(clicks: PointerClickCount, release: Int) throws {
    let mouse = FakeMouse()
    let hasAgreed = Locked(false), recoveryHasArrived = Locked(false)
    let kernel = Locked<SafetyKernel?>(nil)
    // The question about the release comes before the kernel's last word, and the output reads its own permission after
    // that.
    mouse.duringQuestion.once(atPass: 2 * release + 1) { hasAgreed.value = true }
    let output = pointerOutput(mouse, authority: {
        if hasAgreed.value, let kernel = kernel.value {
            hasAgreed.value = false
            mouse.pointer = DesktopPoint(x: 600, y: 450)
            kernel.forceFailOpen()
            kernel.drainPointerCleanupForTests()
            recoveryHasArrived.value = kernel.pointerButtonCleanupLedgerIsEmpty
        }
        return readyPointerAuthority
    })
    let click = try ArmedPointerEffect(output: output,
                                       plan: .moveAndClick(target: nativePointerTarget, count: clicks))
    kernel.value = click.kernel

    #expect(try click.perform() == click.brokenOffAndCleaned(presses: release))

    #expect(recoveryHasArrived.value)
    click.kernel.drainPointerCleanupForTests()
    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(click.kernel.pointerReleaseDebtIsSettled)
    #expect(try click.kernel.shutDown() == .safeToTerminate)
    // The last release is the one of the recovery, at the pointer.
    #expect(mouse.types == clickEventTypes(release))
    #expect(mouse.events.last?.location == CGPoint(x: 600, y: 450))
}

@Test("A triple click that breaks off at its second press lets the button go",
      arguments: fiveNativeButtonCases, [LostAuthority.permission, .session])
func tripleClickThatBreaksOffLetsTheButtonGo(
    mapping: (PointerButton, CGEventType, CGEventType, Int64), lost: LostAuthority
) throws {
    let (button, down, up, number) = mapping
    let authority = ClickAuthority()
    let mouse = FakeMouse()
    // The fourth event is the second press.
    mouse.afterPosting.once(atPass: 4) { authority.lose(lost) }
    let output = pointerOutput(mouse, authority: { authority.output.value })
    let click = try ArmedPointerEffect(
        output: output, plan: .moveAndClick(target: nativePointerTarget, button: button, count: .three))
    authority.kernel.value = click.kernel

    #expect(try click.perform() == click.brokenOffAndCleaned(presses: 2))

    #expect(click.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(output.isAvailable == (lost == .session))
    #expect(mouse.types == clickEventTypes(2, down: down, up: up))
    #expect(mouse.events.dropFirst().allSatisfy { $0.buttonNumber == number })
    // The last release only frees the button. It does not count as part of a double click.
    #expect(mouse.events.map(\.clickState) == [0, 1, 1, 2, 1])
}
