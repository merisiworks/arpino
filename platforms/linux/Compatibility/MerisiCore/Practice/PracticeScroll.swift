/// A Practice-only document viewport. These coordinates never identify a
/// system pointer, native scroll event, or output target.
public struct PracticeScrollFrame: Equatable, Sendable {
    public let band: NormalizedGridRect
    public let viewport: NormalizedGridRect
    public let itemContentY: Double
    public let contentOffset: Double
    public let itemViewportY: Double
    public let lineStep: Int
    public let lineHeight: Double
    public let isActive: Bool
    public let isScrolling: Bool
    public let hasScrolled: Bool
}

/// Applies production Free Mode's per-press line-scroll grammar to a bounded
/// local document. Positive visual scroll increases content offset,
/// moving the marked item upward in the clipped viewport.
public struct PracticeScroll: Sendable {
    private let goal: PracticeScrollGoal
    private let viewport: NormalizedGridRect
    private let lineStep: Int
    private let lineHeight: Double
    private var engine = FreeModeEngine()
    private var offset: Double
    private var hasScrolled = false
    private var conflictedHold = false

    public init?(goal: PracticeScrollGoal, viewport: NormalizedGridRect,
                 lineStep: Int) {
        guard goal.viewport == viewport, goal.isValid(in: viewport),
              FreeModeLineScrollPolicy.accepts(step: lineStep)
        else { return nil }
        self.goal = goal
        self.viewport = viewport
        self.lineStep = lineStep
        // The rehearsal document scales its line spacing so even the maximum
        // accepted line count has a bounded, visibly countable local step.
        self.lineHeight = viewport.height * min(0.06, 0.18 / Double(lineStep))
        offset = goal.initialOffset
    }

    public var frame: PracticeScrollFrame {
        PracticeScrollFrame(
            band: goal.band, viewport: viewport,
            itemContentY: goal.itemContentY, contentOffset: offset,
            itemViewportY: goal.itemContentY - offset,
            lineStep: lineStep, lineHeight: lineHeight,
            isActive: engine.snapshot.isActive,
            isScrolling: engine.snapshot.scrollDirection != nil,
            hasScrolled: hasScrolled && offset != goal.initialOffset)
    }

    public var hasHeldDirections: Bool {
        !engine.snapshot.heldScrollDirections.isEmpty
    }

    public mutating func enter() {
        _ = engine.enter(); conflictedHold = false
    }

    public mutating func leave() { _ = engine.exit() }

    @discardableResult
    public mutating func direction(_ direction: FreeModeScrollDirection,
                                   held: Bool) -> Bool {
        let wasHeld = engine.snapshot.heldScrollDirections.contains(direction)
        if held {
            if engine.snapshot.heldScrollDirections.isEmpty { conflictedHold = false }
            _ = engine.holdScroll(direction)
            if engine.snapshot.heldScrollDirections.count > 1 { conflictedHold = true }
        } else { _ = engine.releaseScroll(direction) }
        guard held, !wasHeld, !conflictedHold else { return false }
        let sign: Double
        switch direction {
        case .up: sign = -1
        case .down: sign = 1
        case .left, .right: return false
        }
        let next = min(max(offset + sign * lineHeight * Double(lineStep), 0),
                       viewport.height)
        guard next.isFinite, next != offset else { return false }
        offset = next
        hasScrolled = true
        return true
    }

    /// A zero-time or clamped hold cannot submit an attempt. The item must
    /// stop after actual local travel and every scroll direction must be up.
    public func stoppedPoint() -> NormalizedGridPoint? {
        guard engine.snapshot.isActive, !hasHeldDirections, hasScrolled,
              offset != goal.initialOffset, !conflictedHold else { return nil }
        let y = goal.itemContentY - offset
        guard y >= goal.band.y, y <= goal.band.y + goal.band.height else {
            return nil
        }
        return NormalizedGridPoint(x: viewport.x + viewport.width / 2, y: y)
    }
}
