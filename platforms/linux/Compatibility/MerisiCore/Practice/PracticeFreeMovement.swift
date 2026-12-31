/// A Practice-only position. It has no relationship to the system pointer.
public struct PracticeFreeMovementFrame: Equatable, Sendable {
    public let marker: NormalizedGridPoint
    public let target: NormalizedGridRect
    public let isActive: Bool
    public let isMoving: Bool
    public let hasMoved: Bool
}

/// Uses the same held-key and speed grammar as production Free Mode, but
/// applies the detached planner only to a bounded local marker.
public struct PracticeFreeMovement: Sendable {
    private let target: NormalizedGridRect
    private let safeRegion: NormalizedGridRect
    private let fieldWidth: Double
    private let fieldHeight: Double
    private var engine = FreeModeEngine()
    private var planner: FreeModeMotionPlanner
    private var marker: NormalizedGridPoint
    private var hasMoved = false

    public init?(target: NormalizedGridRect, safeRegion: NormalizedGridRect,
                 fieldWidth: Double, fieldHeight: Double,
                 policy: FreeModeMotionPolicy) {
        guard fieldWidth.isFinite, fieldWidth > 0,
              fieldHeight.isFinite, fieldHeight > 0,
              safeRegion.x.isFinite, safeRegion.y.isFinite,
              safeRegion.width.isFinite, safeRegion.height.isFinite,
              target.x.isFinite, target.y.isFinite,
              target.width.isFinite, target.height.isFinite,
              target.width > 0, target.height > 0,
              safeRegion.x >= 0, safeRegion.y >= 0,
              safeRegion.width > 0, safeRegion.height > 0,
              safeRegion.x + safeRegion.width <= 1,
              safeRegion.y + safeRegion.height <= 1,
              target.x >= safeRegion.x, target.y >= safeRegion.y,
              target.x + target.width <= safeRegion.x + safeRegion.width,
              target.y + target.height <= safeRegion.y + safeRegion.height
        else { return nil }
        self.target = target
        self.safeRegion = safeRegion
        self.fieldWidth = fieldWidth
        self.fieldHeight = fieldHeight
        self.planner = FreeModeMotionPlanner(policy: policy)
        self.marker = NormalizedGridPoint(
            x: safeRegion.x + safeRegion.width / 2,
            y: safeRegion.y + safeRegion.height / 2)
    }

    public var frame: PracticeFreeMovementFrame {
        PracticeFreeMovementFrame(marker: marker, target: target,
            isActive: engine.snapshot.isActive,
            isMoving: engine.snapshot.direction != nil,
            hasMoved: hasMoved)
    }

    public var hasHeldDirections: Bool { !engine.snapshot.heldDirections.isEmpty }

    public mutating func enter() { _ = engine.enter(); planner.reset() }

    public mutating func leave() { _ = engine.exit(); planner.reset() }

    public mutating func direction(_ direction: FreeModeDirection, held: Bool,
                                   atNanoseconds now: UInt64) {
        if held { _ = engine.hold(direction) }
        else { _ = engine.release(direction) }
        planner.reset()
        _ = planner.sample(engine.snapshot, atSeconds: Double(now) / 1_000_000_000)
    }

    public mutating func speed(_ speed: FreeModeSpeedModifier, held: Bool,
                               atNanoseconds now: UInt64) {
        if held { _ = engine.holdSpeed(speed) }
        else { _ = engine.releaseSpeed(speed) }
        planner.reset()
        _ = planner.sample(engine.snapshot, atSeconds: Double(now) / 1_000_000_000)
    }

    /// Returns true only when a finite, nonzero displacement was applied.
    @discardableResult
    public mutating func sample(atNanoseconds now: UInt64) -> Bool {
        let delta = planner.sample(engine.snapshot,
                                   atSeconds: Double(now) / 1_000_000_000)
        let x = min(max(marker.x + delta.x / fieldWidth, safeRegion.x),
                    safeRegion.x + safeRegion.width)
        let y = min(max(marker.y + delta.y / fieldHeight, safeRegion.y),
                    safeRegion.y + safeRegion.height)
        guard x.isFinite, y.isFinite, x != marker.x || y != marker.y else { return false }
        marker = NormalizedGridPoint(x: x, y: y)
        hasMoved = true
        return true
    }

    /// A stop is an attempt only after actual local travel; zero-time taps,
    /// opposing holds, and edge-clamped input remain neutral.
    public func stoppedPoint() -> NormalizedGridPoint? {
        guard engine.snapshot.isActive, !hasHeldDirections, hasMoved else { return nil }
        return marker
    }
}
