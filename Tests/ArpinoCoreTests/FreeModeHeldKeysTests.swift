import Testing
@testable import ArpinoCore

private extension FreeModeHeldKeys {
    @discardableResult
    mutating func press(_ key: FreeModeKey) -> FreeModeHeldKeys {
        change(key, isHeld: true)
        return self
    }

    @discardableResult
    mutating func release(_ key: FreeModeKey) -> FreeModeHeldKeys {
        change(key, isHeld: false)
        return self
    }
}

@Test("Free Mode follows the held direction keys, and opposite keys cancel each other")
func directionKeysCombine() {
    var keys = FreeModeHeldKeys()
    #expect(keys.press(.direction(.up)).direction == .up)
    #expect(keys.press(.direction(.right)).direction == .upRight)
    #expect(keys.press(.direction(.down)).direction == .right)
    #expect(keys.release(.direction(.right)).direction == nil)
    #expect(keys.release(.direction(.up)).direction == .down)
}

@Test("Every set of direction keys gives its sum, at the same speed in every direction")
func vectorIsSumOfKeys() {
    for bits in 0..<16 {
        let held = Set(Direction.allCases.enumerated()
            .filter { bits >> $0.offset & 1 == 1 }.map(\.element))
        let x = (held.contains(.right) ? 1.0 : 0) - (held.contains(.left) ? 1 : 0)
        let y = (held.contains(.down) ? 1.0 : 0) - (held.contains(.up) ? 1 : 0)
        let length = (x * x + y * y).squareRoot()
        guard let unit = FreeModeVector(held: held)?.distance(1) else {
            #expect(length == 0)
            continue
        }
        #expect(abs(unit.x - x / length) < 1e-12)
        #expect(abs(unit.y - y / length) < 1e-12)
    }
}

@Test("A key counts once, however often its press arrives")
func repeatedPressCountsOnce() {
    var keys = FreeModeHeldKeys()
    let first = keys.press(.direction(.left))
    #expect(first.heldDirections == [.left])
    #expect(keys.press(.direction(.left)) == first)
    #expect(keys.release(.direction(.left)) == FreeModeHeldKeys())
}

@Test("The scroll keys and the direction keys do not touch each other")
func scrollKeysAreSeparate() {
    var keys = FreeModeHeldKeys()
    keys.press(.direction(.right))
    #expect(keys.press(.scroll(.up)).direction == .right)
    #expect(keys.press(.scroll(.right)).scrollDirection == .upRight)
    #expect(keys.press(.scroll(.down)).scrollDirection == .right)
    #expect(keys.release(.scroll(.right)).scrollDirection == nil)
    #expect(keys.direction == .right)
}

@Test("The fastest held speed key counts, and its release gives the next one back")
func fastestSpeedKeyCounts() {
    var keys = FreeModeHeldKeys()
    #expect(keys.speedClass == .base)
    #expect(keys.press(.speed(.slow)).speedClass == .slow)
    #expect(keys.press(.speed(.fast2)).speedClass == .fast2)
    #expect(keys.press(.speed(.fast4)).speedClass == .fast4)
    #expect(keys.press(.speed(.fast8)).speedClass == .fast8)
    #expect(keys.release(.speed(.fast8)).speedClass == .fast4)
    #expect(keys.release(.speed(.fast4)).speedClass == .fast2)
    #expect(keys.release(.speed(.fast2)).speedClass == .slow)
    #expect(keys.release(.speed(.slow)).speedClass == .base)
}

@Test("The first button key keeps the button until its own release")
func firstButtonKeyCounts() {
    var keys = FreeModeHeldKeys()
    #expect(keys.press(.button(.primary)).heldButton == .primary)
    #expect(keys.press(.button(.secondary)).heldButton == .primary)
    #expect(keys.release(.button(.secondary)).heldButton == .primary)
    #expect(keys.release(.button(.primary)) == FreeModeHeldKeys())
}

@Test("Free Mode can take over what the keyboard says is held, and keeps its button key")
func keyboardStateReplacesKeys() {
    var keys = FreeModeHeldKeys()
    keys.press(.direction(.left))
    keys.press(.speed(.slow))
    keys.press(.button(.primary))
    keys.hold(exactly: HeldContributions(directions: [.down], scrollDirections: [.up], speeds: [.fast2]))
    #expect(keys.heldDirections == [.down])
    #expect(keys.heldScrollDirections == [.up])
    #expect(keys.heldSpeedModifiers == [.fast2])
    #expect(keys.heldButton == .primary)
}
