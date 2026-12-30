import AppKit
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// Scrolls, and the click that ends Free Mode.

/// The fields that apps read from a scroll event.
private struct ScrollEvent: Equatable {
    /// Horizontal, then vertical.
    let lines: [Int64], points: [Int64]
    let isContinuous: Bool

    init(lines: [Int64], points: [Int64], isContinuous: Bool) {
        (self.lines, self.points, self.isContinuous) = (lines, points, isContinuous)
    }

    /// What the app makes for this step.
    init?(_ step: PointerEffectPrimitive) {
        guard let event = MacPointerEventFactory.event(step, at: DesktopPoint(x: 640, y: 480)) else { return nil }
        self.init(
            lines: [.scrollWheelEventDeltaAxis2, .scrollWheelEventDeltaAxis1].map { event.getIntegerValueField($0) },
            points: [.scrollWheelEventPointDeltaAxis2, .scrollWheelEventPointDeltaAxis1]
                .map { event.getIntegerValueField($0) },
            isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0)
    }
}

@Test("A scroll in points keeps its distance on both axes")
func pointScrollKeepsItsDistance() throws {
    let event = try #require(ScrollEvent(.scroll(PointerPixelScrollDelta(horizontal: -2, vertical: 3))))
    #expect(event.points == [-2, 3])
    #expect(event.isContinuous)
}

@Test("A scroll in lines keeps its lines on both axes",
      arguments: [(-2, 3), (100, -100), (-100, 100), (0, 1), (1, 0)] as [(Int32, Int32)])
func lineScrollKeepsItsLinesOnBothAxes(horizontal: Int32, vertical: Int32) {
    let lines = [Int64(horizontal), Int64(vertical)]
    // macOS counts ten points for a line.
    #expect(ScrollEvent(.lineScroll(PointerLineScrollDelta(horizontal: horizontal, vertical: vertical)))
        == ScrollEvent(lines: lines, points: lines.map { $0 * 10 }, isContinuous: false))
}

private let scrolls: [PointerEffectPlan] = [
    .lineScrollOnly(PointerLineScrollDelta(horizontal: 0, vertical: -1)),
    .scrollOnly(PointerPixelScrollDelta(horizontal: 2, vertical: 0)),
]

/// macOS shows nowhere that something scrolls. Fast scrolling must not stop for a wait that can only fail.
@Test("A scroll happens where the pointer is, and Arpino does not wait for it",
      arguments: scrolls, [.arrives, .isLate(400), .isTaken] as [FakeMouse.Fate])
func scrollHappensWhereThePointerIs(plan: PointerEffectPlan, fate: FakeMouse.Fate) {
    let mouse = FakeMouse(pointer: DesktopPoint(x: 640, y: 480))
    let start = mouse.nowNanoseconds
    mouse.next(fate)
    #expect(pointerOutput(mouse).perform(nativePointerRequest(plan: plan)) == [.posted])
    #expect(mouse.events == [PostedPointerEvent(.scrollWheel, at: CGPoint(x: 640, y: 480))])
    #expect(mouse.nowNanoseconds == start)
}

@Test("A scroll needs a distance within its limits, current displays and a pointer that can be read")
func scrollNeedsADistanceWithinItsLimits() {
    func answer(_ plan: PointerEffectPlan, displayGeneration: UInt64 = 11,
                authority: MacPointerOutputAuthority = readyPointerAuthority,
                pointer: DesktopPoint? = nativePointerTarget) -> PointerEffectPreparationResult {
        pointerOutput(FakeMouse(pointer: pointer), authority: { authority })
            .begin(nativePointerRequest(displayGeneration: displayGeneration, plan: plan))
    }
    for (horizontal, vertical) in [(0, 0), (101, 0), (0, -101), (.min, 1)] as [(Int32, Int32)] {
        #expect(answer(.lineScrollOnly(.init(horizontal: horizontal, vertical: vertical))) == .unavailable)
        #expect(answer(.scrollOnly(.init(horizontal: horizontal, vertical: vertical))) == .unavailable)
    }
    for plan in [PointerEffectPlan.lineScrollOnly(.init(horizontal: -100, vertical: 100)),
                 .scrollOnly(.init(horizontal: -100, vertical: 100))] {
        #expect(answer(plan) == .ready)
        #expect(answer(plan, displayGeneration: 12) == .stale)
        #expect(answer(plan, authority: pointerAuthority(isOpen: false, hasPermission: false)) == .unavailable)
        #expect(answer(plan, pointer: nil) == .unavailable)
    }
}

@Test("The person can move the mouse while a scroll key is down. The scroll goes on", arguments: scrolls)
func scrollGoesOnWhileThePointerMoves(plan: PointerEffectPlan) throws {
    let step = try #require(plan.primitives.first), mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { twoDisplayPointerAuthority })
    try #require(output.begin(requestInFreeMode(plan)) == .ready)
    let result = output.post(step, submissionProbe: { _ in
        mouse.pointer = DesktopPoint(x: -50, y: 20)
        return true
    }, submissionIsCurrent: { true }, didSubmit: { _ in })
    #expect(result == .posted && mouse.events.map(\.location) == [postedPointerTarget])
}

// MARK: The click that ends Free Mode

/// When the pointer leaves the place where it was as the key came up. The hand can still roll a trackball then.
enum MomentOfAMovement: CaseIterable, Sendable { case beforeTheClick, duringTheLastLook, betweenPressAndRelease }

/// The first place is on the other display, the second on the same one, and the last cannot be read.
@Test("The click that ends Free Mode goes to its place, wherever the pointer is by then",
      arguments: [DesktopPoint(x: -50, y: 20), DesktopPoint(x: 1_383, y: 21), nil], MomentOfAMovement.allCases)
func clickGoesToItsPlace(pointer: DesktopPoint?, moment: MomentOfAMovement) throws {
    let mouse = FakeMouse(), output = pointerOutput(mouse, authority: { twoDisplayPointerAuthority })
    if moment == .beforeTheClick { mouse.pointer = pointer }
    try #require(output.begin(clickThatEndsFreeMode) == .ready)
    let askedAbout = Collector<DesktopPoint>()
    let result = output.post(.buttonDown(.primary), submissionProbe: {
        askedAbout.append($0)
        if moment == .duringTheLastLook { mouse.pointer = pointer }
        return true
    }, submissionIsCurrent: { true }, didSubmit: { _ in })
    #expect(result == .posted && askedAbout.values == [DesktopPoint(x: 1_384, y: 21)])
    if moment == .betweenPressAndRelease { mouse.pointer = pointer }
    #expect(output.isAvailable)
    #expect(output.step(.buttonUp(.primary)) == .posted)
    #expect(mouse.events.map(\.location) == [postedPointerTarget, postedPointerTarget])
}

// MARK: The kernel

@Test("The kernel reports a scroll as done after its one event, and no button is held")
func kernelReportsAScrollAsDoneAfterItsOneEvent() throws {
    let mouse = FakeMouse()
    let lines = PointerLineScrollDelta(horizontal: 3, vertical: -4)
    let scroll = try ArmedPointerEffect(output: pointerOutput(mouse), plan: .lineScrollOnly(lines))

    #expect(try scroll.perform() == PointerEffectAcknowledgement(request: scroll.request, outcome: .committed))

    #expect(mouse.types == [.scrollWheel])
    #expect(scroll.kernel.pointerButtonCleanupLedgerIsEmpty)
    #expect(scroll.kernel.runtimeHeartbeatWatchdogTick() == .inactive)
}
