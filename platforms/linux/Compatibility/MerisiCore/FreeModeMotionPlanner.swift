/// Explicit arithmetic policy for a dormant, pure Free Mode motion planner.
/// There are no packaged defaults here: the caller chooses the slow multiplier,
/// linear ease-in duration, and elapsed-step cap for later human tuning.
public struct FreeModeMotionPolicy: Equatable, Sendable {
    public let baseLogicalUnitsPerSecond: Double
    public let easeInMilliseconds: Double
    public let slowMultiplier: Double
    public let maximumElapsedSeconds: Double

    /// Base speed and ease-in retain the configuration's bounds. Slow is in
    /// (0, 1]; the per-sample time cap is in (0, 0.25] seconds. The latter is an
    /// engineering bound for this planner, not a configuration-schema change.
    /// Invalid policy values are rejected before a planner can be constructed.
    public init?(
        baseLogicalUnitsPerSecond: Double,
        easeInMilliseconds: Double,
        slowMultiplier: Double,
        maximumElapsedSeconds: Double
    ) {
        guard baseLogicalUnitsPerSecond.isFinite,
              baseLogicalUnitsPerSecond > 0,
              baseLogicalUnitsPerSecond <= 10_000,
              easeInMilliseconds.isFinite,
              (0...2000).contains(easeInMilliseconds),
              slowMultiplier.isFinite,
              slowMultiplier > 0,
              slowMultiplier <= 1,
              maximumElapsedSeconds.isFinite,
              maximumElapsedSeconds > 0,
              maximumElapsedSeconds <= 0.25
        else { return nil }

        self.baseLogicalUnitsPerSecond = baseLogicalUnitsPerSecond
        self.easeInMilliseconds = easeInMilliseconds
        self.slowMultiplier = slowMultiplier
        self.maximumElapsedSeconds = maximumElapsedSeconds
    }

    func multiplier(for speedClass: FreeModeSpeedClass) -> Double {
        switch speedClass {
        case .base: 1
        case .slow: slowMultiplier
        case .fast2: 2
        case .fast4: 4
        case .fast8: 8
        }
    }

    fileprivate func speed(for speedClass: FreeModeSpeedClass) -> Double {
        baseLogicalUnitsPerSecond * multiplier(for: speedClass)
    }
}

/// Fractional relative logical displacement: positive x is right and positive
/// y is down, matching Core's normalized grid axes. This is neither an absolute
/// cursor position nor a pointer effect, execution request, or output authority.
public struct FreeModeMotionDelta: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public static let zero = FreeModeMotionDelta(x: 0, y: 0)
}

/// Deterministic arithmetic over accepted FreeModeEngine snapshots. The engine
/// remains the owner of direction resolution and speed-modifier precedence.
/// Callers provide finite, nonnegative monotonic seconds; no clock is read here.
///
/// The first moving sample establishes a baseline and returns zero. A changed
/// resolved direction or unobserved speed change starts a fresh baseline/ramp.
/// An explicit speed edge can preserve the current ramp via changeSpeed.
/// Changes only to held keys, button, or scroll presentation
/// do not restart movement while resolved direction and speed remain equal.
///
/// Neutral/inactive input, invalid time, repeated/backward time, or reset clears
/// all timing state and returns no movement. The next valid moving sample is a
/// new baseline. Callers must deliver interruptions or call reset, including a
/// session change that would otherwise look like identical snapshots. This type
/// does not detect lifecycle changes or validate session/output authority.
///
/// Each interval is capped. Excess time is discarded, including for ramp age;
/// the full supplied timestamp becomes the next baseline, leaving no time debt.
/// Linear speed rises from zero to the selected speed over easeInMilliseconds,
/// then stays constant. Integrating the ramp (rather than endpoint velocity)
/// makes displacement independent of frame subdivision below the elapsed cap.
public struct FreeModeMotionPlanner: Sendable {
    private let policy: FreeModeMotionPolicy
    private var previous: Sample?

    public init(policy: FreeModeMotionPolicy) {
        self.policy = policy
    }

    /// Cancels timing without changing engine state or producing any output.
    public mutating func reset() {
        previous = nil
    }

    /// Runtime freezes its local sample clock across a speed edge. Preserve
    /// only earned ramp age, with no retroactive travel at the new speed.
    mutating func changeSpeed(to snapshot: FreeModeSnapshot) {
        guard let last = previous, snapshot.isActive, snapshot.direction == last.direction else {
            reset()
            return
        }
        previous = Sample(time: last.time, direction: last.direction,
                          speed: snapshot.speedClass, rampAge: last.rampAge)
    }

    public mutating func sample(
        _ snapshot: FreeModeSnapshot,
        atSeconds now: Double
    ) -> FreeModeMotionDelta {
        guard now.isFinite, now >= 0,
              snapshot.isActive, let direction = snapshot.direction
        else {
            reset()
            return .zero
        }
        if let previous, now <= previous.time {
            reset()
            return .zero
        }
        guard let previous,
              previous.direction == direction,
              previous.speed == snapshot.speedClass
        else {
            previous = Sample(time: now, direction: direction, speed: snapshot.speedClass, rampAge: 0)
            return .zero
        }

        let elapsed = min(now - previous.time, policy.maximumElapsedSeconds)
        let duration = policy.easeInMilliseconds / 1000
        let weightedElapsed: Double
        if duration > 0 {
            let rampTime = min(elapsed, max(0, duration - previous.rampAge))
            let startFraction = previous.rampAge / duration
            let endFraction = (previous.rampAge + rampTime) / duration
            weightedElapsed = rampTime * ((startFraction + endFraction) / 2)
                + (elapsed - rampTime)
        } else {
            weightedElapsed = elapsed
        }
        self.previous = Sample(
            time: now,
            direction: direction,
            speed: snapshot.speedClass,
            rampAge: min(duration, previous.rampAge + elapsed)
        )

        let distance = policy.speed(for: snapshot.speedClass) * weightedElapsed
        let unit = directionUnit(direction)
        return FreeModeMotionDelta(x: unit.x * distance, y: unit.y * distance)
    }

    private struct Sample: Sendable {
        let time: Double
        let direction: FreeModeVector
        let speed: FreeModeSpeedClass
        let rampAge: Double
    }

    private func directionUnit(_ direction: FreeModeVector) -> (x: Double, y: Double) {
        let diagonal = 0.5.squareRoot()
        return switch direction {
        case .up: (0, -1)
        case .down: (0, 1)
        case .left: (-1, 0)
        case .right: (1, 0)
        case .upLeft: (-diagonal, -diagonal)
        case .upRight: (diagonal, -diagonal)
        case .downLeft: (-diagonal, diagonal)
        case .downRight: (diagonal, diagonal)
        }
    }
}
