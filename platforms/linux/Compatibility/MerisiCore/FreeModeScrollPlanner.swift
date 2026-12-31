/// Explicit arithmetic policy for a pure, dormant Free Mode scroll planner.
/// There is no packaged elapsed cap: each caller supplies that engineering
/// bound for later runtime integration and human tuning.
public struct FreeModeScrollPolicy: Equatable, Sendable {
    public let continuousLogicalUnitsPerSecond: Double
    public let maximumElapsedSeconds: Double

    /// The configured rate is finite and in (0, 10_000]; the per-sample cap
    /// is finite and in (0, 0.25]. Invalid values cannot construct a planner.
    public init?(
        continuousLogicalUnitsPerSecond: Double,
        maximumElapsedSeconds: Double
    ) {
        guard continuousLogicalUnitsPerSecond.isFinite,
              continuousLogicalUnitsPerSecond > 0,
              continuousLogicalUnitsPerSecond <= 10_000,
              maximumElapsedSeconds.isFinite,
              maximumElapsedSeconds > 0,
              maximumElapsedSeconds <= 0.25
        else { return nil }

        self.continuousLogicalUnitsPerSecond = continuousLogicalUnitsPerSecond
        self.maximumElapsedSeconds = maximumElapsedSeconds
    }
}

/// Fractional semantic scroll displacement: positive horizontal is right and
/// positive vertical is down in Core's normalized visual axes. This is scroll
/// intent only, not a native event, integer tick, or output request.
public struct FreeModeScrollDelta: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public static let zero = FreeModeScrollDelta(x: 0, y: 0)
}

/// Deterministic arithmetic over accepted FreeModeEngine snapshots. The engine
/// resolves scroll direction; this planner reads no clock and schedules no work.
/// The first valid directional sample is a baseline. Direction changes,
/// interruption, invalid or stale time, and reset discard their interval with
/// no time debt. Duplicate holds retain the same resolved direction and carry
/// timing forward. Only the guarded held-scroll path supplies a speed multiplier.
public struct FreeModeScrollPlanner: Sendable {
    private let policy: FreeModeScrollPolicy
    private var previous: Sample?

    public init(policy: FreeModeScrollPolicy) {
        self.policy = policy
    }

    /// Cancels timing without changing engine state or producing output.
    public mutating func reset() {
        previous = nil
    }

    public mutating func sample(
        _ snapshot: FreeModeSnapshot,
        atSeconds now: Double
    ) -> FreeModeScrollDelta {
        sample(snapshot, atSeconds: now, speedMultiplier: 1, mapping: nil)
    }

    /// Accelerate held pixels only. Preserve the requested direction at the
    /// per-event ceiling, with no excess distance to replay after a stall.
    /// An invalid base mapping must still reach the quantizer's refusal.
    mutating func sample(
        _ snapshot: FreeModeSnapshot,
        atSeconds now: Double,
        speedMultiplier: Double,
        mapping: FreeModeScrollPixelMapping?
    ) -> FreeModeScrollDelta {
        guard now.isFinite, now >= 0,
              snapshot.isActive, let direction = snapshot.scrollDirection
        else {
            reset()
            return .zero
        }
        if let previous, now <= previous.time {
            reset()
            return .zero
        }
        guard let previous, previous.direction == direction else {
            previous = Sample(time: now, direction: direction)
            return .zero
        }

        let elapsed = min(now - previous.time, policy.maximumElapsedSeconds)
        self.previous = Sample(time: now, direction: direction)
        let base = policy.continuousLogicalUnitsPerSecond * elapsed
        let unit = directionUnit(direction)
        var distance = base * speedMultiplier
        if speedMultiplier > 1, let mapping {
            let limit = Double(mapping.maximumPixelsPerAxisPerRequest)
                / mapping.pixelsPerLogicalUnit / max(abs(unit.x), abs(unit.y))
            distance = min(distance, max(base, limit))
        }
        return FreeModeScrollDelta(x: unit.x * distance, y: unit.y * distance)
    }

    private struct Sample: Sendable {
        let time: Double
        let direction: FreeModeScrollVector
    }

    private func directionUnit(_ direction: FreeModeScrollVector) -> (x: Double, y: Double) {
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
