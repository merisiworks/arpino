/// The direction that the held keys give together.
public enum FreeModeVector: CaseIterable, Sendable {
    case up, down, left, right
    case upLeft, upRight, downLeft, downRight

    /// Opposite keys cancel each other. Nil if nothing is left.
    public init?(held: Set<Direction>) {
        func balance(_ positive: Direction, _ negative: Direction) -> Int {
            (held.contains(positive) ? 1 : 0) - (held.contains(negative) ? 1 : 0)
        }
        switch (balance(.up, .down), balance(.right, .left)) {
        case (1, 0): self = .up
        case (-1, 0): self = .down
        case (0, -1): self = .left
        case (0, 1): self = .right
        case (1, -1): self = .upLeft
        case (1, 1): self = .upRight
        case (-1, -1): self = .downLeft
        case (-1, 1): self = .downRight
        default: return nil
        }
    }

    /// This many points in this direction.
    func distance(_ length: Double) -> FreeModeDistance {
        let diagonal = length * 0.5.squareRoot()
        return switch self {
        case .up: FreeModeDistance(x: 0, y: -length)
        case .down: FreeModeDistance(x: 0, y: length)
        case .left: FreeModeDistance(x: -length, y: 0)
        case .right: FreeModeDistance(x: length, y: 0)
        case .upLeft: FreeModeDistance(x: -diagonal, y: -diagonal)
        case .upRight: FreeModeDistance(x: diagonal, y: -diagonal)
        case .downLeft: FreeModeDistance(x: -diagonal, y: diagonal)
        case .downRight: FreeModeDistance(x: diagonal, y: diagonal)
        }
    }

    var name: String {
        switch self {
        case .up: "up"
        case .down: "down"
        case .left: "left"
        case .right: "right"
        case .upLeft: "up-left"
        case .upRight: "up-right"
        case .downLeft: "down-left"
        case .downRight: "down-right"
        }
    }
}

enum FreeModeSpeedClass: CaseIterable, Sendable {
    case base, slow, fast2, fast4, fast8

    var multiplier: Double {
        switch self {
        case .base: 1
        case .slow: 0.25
        case .fast2: 2
        case .fast4: 4
        case .fast8: 8
        }
    }
}

public enum FreeModeSpeedModifier: CaseIterable, Sendable {
    case slow, fast2, fast4, fast8
}

/// The keys that Free Mode holds, and what they give together.
public struct FreeModeHeldKeys: Equatable, Sendable {
    var heldDirections: Set<Direction> = []
    var heldScrollDirections: Set<Direction> = []
    var heldSpeedModifiers: Set<FreeModeSpeedModifier> = []
    /// The button whose key is down. A second button key does nothing until its release.
    public var heldButton: PointerButton?

    public init() {}

    public var direction: FreeModeVector? { FreeModeVector(held: heldDirections) }
    var scrollDirection: FreeModeVector? { FreeModeVector(held: heldScrollDirections) }

    /// The fastest held speed key wins.
    var speedClass: FreeModeSpeedClass {
        if heldSpeedModifiers.contains(.fast8) { return .fast8 }
        if heldSpeedModifiers.contains(.fast4) { return .fast4 }
        if heldSpeedModifiers.contains(.fast2) { return .fast2 }
        return heldSpeedModifiers.contains(.slow) ? .slow : .base
    }
}

/// A key of Free Mode, by what it does.
enum FreeModeKey: Hashable, Sendable {
    case direction(Direction)
    case scroll(Direction)
    case speed(FreeModeSpeedModifier)
    case button(PointerButton)
}

extension FreeModeHeldKeys {
    /// A key went down or up.
    mutating func change(_ key: FreeModeKey, isHeld: Bool) {
        switch key {
        case .direction(let direction): heldDirections.set(direction, isHeld)
        case .scroll(let direction): heldScrollDirections.set(direction, isHeld)
        case .speed(let speed): heldSpeedModifiers.set(speed, isHeld)
        case .button(let button) where isHeld: heldButton = heldButton ?? button
        case .button(let button): if heldButton == button { heldButton = nil }
        }
    }

    /// Takes these keys as held, and no others. A button key stays as it is.
    mutating func hold(exactly keys: HeldContributions) {
        heldDirections = keys.directions
        heldScrollDirections = keys.scrollDirections
        heldSpeedModifiers = keys.speeds
    }
}

private extension Set {
    mutating func set(_ member: Element, _ isMember: Bool) {
        if isMember { insert(member) } else { remove(member) }
    }
}
