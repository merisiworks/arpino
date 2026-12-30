@testable import ArpinoCore
import Testing

private func held(_ directions: Set<Direction>, _ speeds: Set<FreeModeSpeedModifier> = []) -> FreeModeHeldKeys {
    var keys = FreeModeHeldKeys()
    keys.heldDirections = directions
    keys.heldSpeedModifiers = speeds
    return keys
}

private func isNear(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Test("One step is as long as the speed times its time, in every direction")
func stepLength() {
    let straight: [(Set<Direction>, x: Double, y: Double)] = [
        ([.up], 0, -75), ([.down], 0, 75), ([.left], -75, 0), ([.right], 75, 0), ([.left, .right, .up], 0, -75),
    ]
    for (directions, x, y) in straight {
        var planner = FreeModeMotionPlanner(speed: 600, easeInMilliseconds: 0)
        #expect(planner.step(held(directions), seconds: 0.125) == FreeModeDistance(x: x, y: y))
    }
    var diagonal = FreeModeMotionPlanner(speed: 600, easeInMilliseconds: 0)
    let step = diagonal.step(held([.down, .right]), seconds: 0.125)
    #expect(step.x == step.y && step.x > 0)
    #expect(isNear((step.x * step.x + step.y * step.y).squareRoot(), 75))
}

@Test("Without a direction nothing moves", arguments: [[], [.up, .down], [.left, .right]] as [Set<Direction>])
func noDirectionNoStep(directions: Set<Direction>) {
    var planner = FreeModeMotionPlanner(speed: 600, easeInMilliseconds: 0)
    #expect(planner.step(held(directions, [.fast8]), seconds: 0.125) == .zero)
}

@Test("A speed key changes the length of a step", arguments: [
    ([], 75), ([.slow], 18.75), ([.fast2], 150), ([.fast4], 300), ([.fast8], 600), ([.slow, .fast8], 600),
] as [(Set<FreeModeSpeedModifier>, Double)])
func speedKeysChangeStep(speeds: Set<FreeModeSpeedModifier>, distance: Double) {
    var planner = FreeModeMotionPlanner(speed: 600, easeInMilliseconds: 0)
    #expect(planner.step(held([.right], speeds), seconds: 0.125).x == distance)
}

@Test("The slow start covers the same distance, however the time is cut into steps", arguments: [
    [0.5], [0.25, 0.25], [0.125, 0.125, 0.25], [0.03, 0.06, 0.11, 0.1, 0.2],
])
func easeInDoesNotDependOnSteps(seconds: [Double]) {
    var planner = FreeModeMotionPlanner(speed: 600, easeInMilliseconds: 250)
    let distance = seconds.reduce(0) { $0 + planner.step(held([.right]), seconds: $1).x }
    #expect(isNear(distance, 225), "half of the full speed for the first 250 ms, then the full speed")
}

@Test("Only a reset starts slowly again. A new speed does not")
func resetStartsEaseInAgain() {
    var planner = FreeModeMotionPlanner(speed: 600, easeInMilliseconds: 250)
    #expect(isNear(planner.step(held([.right]), seconds: 0.125).x, 18.75))
    #expect(isNear(planner.step(held([.right], [.fast2]), seconds: 0.125).x, 112.5))
    planner.reset()
    #expect(isNear(planner.step(held([.right]), seconds: 0.125).x, 18.75))
}
