/// A distance in points. Positive x is right and positive y is down.
struct FreeModeDistance: Equatable, Sendable {
    let x: Double
    let y: Double

    static let zero = FreeModeDistance(x: 0, y: 0)
}

/// Turns the held keys and a length of time into a distance.
///
/// The speed rises evenly from zero during the ease-in time and then stays the same. The distance is the exact area
/// under that line, so it does not depend on how the time is cut into steps.
struct FreeModeMotionPlanner: Sendable {
    /// In points per second.
    private let speed: Double
    /// In seconds.
    private let easeIn: Double
    /// How long the pointer has moved so far, up to the ease-in time.
    private var age = 0.0

    init(speed: Double, easeInMilliseconds: Double) {
        self.speed = speed
        easeIn = easeInMilliseconds / 1_000
    }

    /// The next step starts slowly again.
    mutating func reset() { age = 0 }

    mutating func step(_ keys: FreeModeHeldKeys, seconds: Double) -> FreeModeDistance {
        guard let direction = keys.direction else { return .zero }
        let easing = min(seconds, easeIn - age)
        var atFullSpeed = seconds - easing
        // The speed in the middle of this time is the average.
        if easing > 0 { atFullSpeed += easing * (age + easing / 2) / easeIn }
        age = min(easeIn, age + seconds)
        return direction.distance(speed * keys.speedClass.multiplier * atFullSpeed)
    }
}
