@testable import ArpinoCore
import Testing

/// 600 points and 600 pixels per second, so 6 in 10 milliseconds.
private func freeModeSteps(easeIn: Double = 0) -> FreeModeSteps {
    var settings = RuntimeSettings.testing.freeMode
    settings.easeInMilliseconds = easeIn
    return FreeModeSteps(settings)
}

private func held(
    _ directions: Set<Direction> = [], scroll: Set<Direction> = [],
    _ speed: FreeModeSpeedModifier? = nil
) -> FreeModeHeldKeys {
    var keys = FreeModeHeldKeys()
    keys.heldDirections = directions
    keys.heldScrollDirections = scroll
    if let speed { keys.heldSpeedModifiers = [speed] }
    return keys
}

private func milliseconds(_ count: UInt64) -> UInt64 { 1_000_000_000 + count * 1_000_000 }
private func isNear(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

// MARK: Time

@Test("A move is as long as the time since the last one")
func moveFollowsTheClock() {
    var steps = freeModeSteps()
    let right = held([.right])
    steps.begin(right, at: milliseconds(0), afterStep: false)
    #expect(isNear(steps.move(right, at: milliseconds(10)).x, 6))
    #expect(isNear(steps.move(right, at: milliseconds(15)).x, 3))
    #expect(steps.move(right, at: milliseconds(15)) == .zero, "no time has passed")
    #expect(isNear(steps.move(right, at: milliseconds(30)).x, 9))
    steps.pause(at: milliseconds(30))
    #expect(steps.move(right, at: milliseconds(40)) == .zero, "the clock stands until the next begin")
}

@Test("A long pause counts as 50 ms, and nothing is made up for later")
func longPauseIsNoJump() {
    let both = held([.right], scroll: [.down])
    for pausesMeanwhile in [false, true] {
        var steps = freeModeSteps(easeIn: 100)
        steps.begin(both, at: milliseconds(0), afterStep: false)
        if pausesMeanwhile {
            steps.pause(at: milliseconds(400))
            steps.begin(both, at: milliseconds(500), afterStep: false)
        }
        #expect(isNear(steps.move(both, at: milliseconds(900)).x, 7.5), "half of the slow start")
        #expect(steps.scroll(both, at: milliseconds(900)) == .down(30))
        #expect(isNear(steps.move(both, at: milliseconds(910)).x, 3.3))
        #expect(steps.scroll(both, at: milliseconds(910)) == .down(6))
    }
}

@Test("The distance depends only on the time, not on its steps or on how long the Mac has been running", arguments: [
    // One second, and the last second of the clock. A Double has no single nanoseconds there.
    1_000_000_000, UInt64.max - 1_000_000_000,
])
func distanceDependsOnlyOnTime(start: UInt64) {
    let both = held([.right], scroll: [.down])
    for milliseconds in [[50, 50], [1, 49, 50], [33, 33, 34], [UInt64](repeating: 10, count: 10)] {
        var steps = freeModeSteps(easeIn: 100), now = start, x = 0.0, pixels: Int32 = 0
        steps.begin(both, at: now, afterStep: false)
        for step in milliseconds {
            now += step * 1_000_000
            x += steps.move(both, at: now).x
            pixels += steps.scroll(both, at: now)?.vertical ?? 0
        }
        #expect(isNear(x, 30) && pixels == -60, "the move has a slow start")
    }
}

@Test("The time that a step takes gives no distance, but the pointer keeps its speed")
func timeOfStepDoesNotCount() {
    var steps = freeModeSteps(easeIn: 100)
    let right = held([.right])
    steps.begin(right, at: milliseconds(0), afterStep: false)
    #expect(isNear(steps.move(right, at: milliseconds(10)).x, 0.3))
    steps.begin(right, at: milliseconds(30), afterStep: true)
    #expect(isNear(steps.move(right, at: milliseconds(40)).x, 2.1), "from 30 to 40 percent of the speed")
}

@Test("If a key changes during a step, the time that the step took still gives no distance")
func pauseDuringStep() {
    var steps = freeModeSteps()
    let right = held([.right])
    steps.begin(right, at: milliseconds(0), afterStep: false)
    #expect(isNear(steps.move(right, at: milliseconds(10)).x, 6))
    steps.pause(at: milliseconds(17))
    steps.begin(right, at: milliseconds(20), afterStep: true)
    #expect(isNear(steps.move(right, at: milliseconds(30)).x, 6))
}

@Test("Nothing counts while the overlay is not up to date, and the time from before is kept")
func pauseKeepsTime() {
    var steps = freeModeSteps()
    let both = held([.right], scroll: [.down])
    steps.begin(both, at: milliseconds(0), afterStep: false)
    steps.pause(at: milliseconds(4))
    steps.pause(at: milliseconds(20))
    steps.begin(both, at: milliseconds(50), afterStep: false)
    #expect(isNear(steps.move(both, at: milliseconds(56)).x, 6))
    #expect(steps.scroll(both, at: milliseconds(56)) == .down(6))
}

@Test("A new speed counts from its own start")
func newSpeedStartsItsOwnTime() {
    var steps = freeModeSteps()
    let right = held([.right])
    steps.begin(right, at: milliseconds(0), afterStep: false)
    steps.speedChanged()
    steps.begin(right, at: milliseconds(8), afterStep: false)
    #expect(isNear(steps.move(right, at: milliseconds(10)).x, 1.2))
}

@Test("Moving and scrolling take turns if keys for both are held")
func movesAndScrollsTakeTurns() {
    var steps = freeModeSteps()
    let both = held([.right], scroll: [.down])
    #expect((0..<4).map { _ in steps.isScroll(both) } == [true, false, true, false])
    #expect((0..<2).map { _ in steps.isScroll(held(scroll: [.down])) } == [true, true])
    #expect((0..<2).map { _ in steps.isScroll(held([.right])) } == [false, false])
    #expect(steps.isScroll(held()) == false)
}

@Test("A scroll goes as far as its speed times its time, in every direction", arguments: [
    ([.up], nil, 0, 6), ([.down], nil, 0, -6), ([.left], nil, 6, 0), ([.right], nil, -6, 0),
    ([.down], .slow, 0, -1), ([.down], .fast2, 0, -12), ([.down], .fast8, 0, -48), ([.up, .left], .fast2, 8, 8),
] as [(Set<Direction>, FreeModeSpeedModifier?, Int32, Int32)])
func scrollLength(directions: Set<Direction>, speed: FreeModeSpeedModifier?, horizontal: Int32, vertical: Int32) {
    var steps = freeModeSteps()
    let keys = held(scroll: directions, speed)
    steps.begin(keys, at: milliseconds(0), afterStep: false)
    #expect(steps.scroll(keys, at: milliseconds(10))
        == PointerPixelScrollDelta(horizontal: horizontal, vertical: vertical))
}

@Test("One step never scrolls farther than one event can, and keeps its direction", arguments: [
    ([.right], -100, 0), ([.down, .left], 100, -100),
] as [(Set<Direction>, Int32, Int32)])
func scrollFitsOneEvent(directions: Set<Direction>, horizontal: Int32, vertical: Int32) {
    var steps = freeModeSteps()
    let fast = held(scroll: directions, .fast8), slow = held(scroll: directions, .slow)
    steps.begin(fast, at: milliseconds(0), afterStep: false)
    // 240 pixels in this time.
    #expect(steps.scroll(fast, at: milliseconds(50))
        == PointerPixelScrollDelta(horizontal: horizontal, vertical: vertical))
    #expect(steps.scroll(slow, at: milliseconds(51)) == nil, "the rest is lost")
}

@Test("A scroll keeps what is less than a pixel, until the direction changes")
func scrollKeepsRest() {
    var steps = freeModeSteps()
    let down = held(scroll: [.down])
    steps.begin(down, at: milliseconds(0), afterStep: false)
    #expect(steps.scroll(down, at: milliseconds(1)) == nil, "0.6 pixels")
    #expect(steps.scroll(down, at: milliseconds(2)) == .down(1))
    steps.resetScroll()
    #expect(steps.scroll(down, at: milliseconds(3)) == nil, "the clock stands")
    steps.begin(down, at: milliseconds(3), afterStep: false)
    #expect(steps.scroll(down, at: milliseconds(4)) == nil)
    #expect(steps.scroll(down, at: milliseconds(5)) == .down(1))
}

// MARK: Whole points

private let display = DesktopRect(x: 0, y: 0, width: 100, height: 100)

private extension FreeModeSteps {
    /// The point where the move ends. The pointer arrives there.
    mutating func arrive(from x: Double, _ y: Double, by dx: Double, _ dy: Double) -> DesktopPoint? {
        let target = target(from: DesktopPoint(x: x, y: y), by: FreeModeDistance(x: dx, y: dy), in: display)
        confirmMove()
        return target
    }
}

@Test("The pointer stays on whole points, and the rest of a move counts for the next one")
func moveKeepsRest() {
    var steps = freeModeSteps()
    #expect(steps.arrive(from: 10, 10, by: 0.4, -0.4) == DesktopPoint(x: 10, y: 10))
    #expect(steps.arrive(from: 10, 10, by: 0.4, -0.4) == DesktopPoint(x: 11, y: 9))
    #expect(steps.arrive(from: 11, 9, by: 0.4, -0.4) == DesktopPoint(x: 11, y: 9))
    #expect(steps.arrive(from: 50, 50, by: 0.4, 0) == DesktopPoint(x: 50, y: 50), "the mouse has moved the pointer")

    _ = steps.arrive(from: 20, 20, by: 0.4, 0)
    steps.resetMove()
    #expect(steps.arrive(from: 20, 20, by: 0.4, 0) == DesktopPoint(x: 20, y: 20))
}

@Test("A move that does not arrive changes nothing about the next one")
func refusedMoveKeepsRest() {
    var steps = freeModeSteps()
    _ = steps.arrive(from: 10, 10, by: 0.4, 0)
    let refused = steps.target(
        from: DesktopPoint(x: 10, y: 10), by: FreeModeDistance(x: 0.3, y: 0), in: display)
    #expect(refused == DesktopPoint(x: 11, y: 10))
    #expect(steps.arrive(from: 10, 10, by: 0.05, 0) == DesktopPoint(x: 10, y: 10), "0.45 and not 0.75")
}

@Test("The pointer stops at the edge of the display and can leave it at once")
func moveStopsAtEdge() {
    var steps = freeModeSteps()
    #expect(steps.arrive(from: 98, 50, by: 40, 0.4) == DesktopPoint(x: 99, y: 50))
    #expect(
        steps.arrive(from: 99, 50, by: -0.6, 0.4) == DesktopPoint(x: 98, y: 51), "only the other axis kept its rest")
    #expect(steps.arrive(from: 1, 1, by: -40, -40) == DesktopPoint(x: 0, y: 0))
}
