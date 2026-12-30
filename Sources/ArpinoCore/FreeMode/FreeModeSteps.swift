/// The steps of Free Mode: how far the pointer moves and the page scrolls from one tick of the timer to the next.
struct FreeModeSteps: Sendable {
    /// In points per second.
    private let scrollSpeed: Double
    private var planner: FreeModeMotionPlanner
    private var pixels = FreeModeScrollPixels()
    private var moveClock = StepClock()
    private var scrollClock = StepClock()
    private var scrollIsNext = true

    /// macOS moves the pointer only by whole points. The rest is added to the next move.
    private struct WholeMove {
        let target: DesktopPoint
        let rest: FreeModeDistance
    }
    private var lastMove: WholeMove?
    private var nextMove: WholeMove?

    init(_ settings: FreeModeSettings) {
        scrollSpeed = settings.scrollSpeed
        planner = FreeModeMotionPlanner(
            speed: settings.pointerSpeed, easeInMilliseconds: settings.easeInMilliseconds)
    }

    // MARK: Time

    /// The next tick counts from now. While the step before was on its way, the time gave no distance, but the pointer
    /// keeps the speed it has reached.
    mutating func begin(_ keys: FreeModeHeldKeys, at now: UInt64, afterStep: Bool) {
        if keys.scrollDirection != nil {
            if afterStep { scrollClock = StepClock() }
            scrollClock.start(at: now)
        }
        if keys.direction != nil {
            if afterStep {
                _ = planner.step(keys, seconds: moveClock.lap(at: now))
                moveClock = StepClock()
            }
            moveClock.start(at: now)
        }
    }

    /// The newest frame is not on screen yet. Nothing moves meanwhile, and that time never counts.
    mutating func pause(at now: UInt64) {
        moveClock.pause(at: now)
        scrollClock.pause(at: now)
    }

    /// The time so far belongs to the old speed, so it gives no distance at the new one.
    mutating func speedChanged() {
        moveClock = StepClock()
        scrollClock = StepClock()
    }

    // MARK: Steps

    /// Whether the next step scrolls. If keys for both are held, the two take turns.
    mutating func isScroll(_ keys: FreeModeHeldKeys) -> Bool {
        guard keys.scrollDirection != nil, keys.direction != nil else { return keys.scrollDirection != nil }
        defer { scrollIsNext.toggle() }
        return scrollIsNext
    }

    /// Nil if it is less than one pixel so far.
    mutating func scroll(_ keys: FreeModeHeldKeys, at now: UInt64) -> PointerPixelScrollDelta? {
        guard let direction = keys.scrollDirection else { return nil }
        let length = scrollSpeed * keys.speedClass.multiplier * scrollClock.lap(at: now)
        let distance = direction.distance(length)
        // One event has a limit for each axis. Both become shorter together, so the direction stays the same.
        let longest = max(abs(distance.x), abs(distance.y)), limit = Double(PointerEffectPlan.longestScroll)
        return pixels.add(longest > limit ? direction.distance(length * limit / longest) : distance)
    }

    mutating func resetScroll() {
        scrollClock = StepClock()
        pixels = FreeModeScrollPixels()
    }

    mutating func move(_ keys: FreeModeHeldKeys, at now: UInt64) -> FreeModeDistance {
        planner.step(keys, seconds: moveClock.lap(at: now))
    }

    mutating func resetMove() {
        planner.reset()
        moveClock = StepClock()
        lastMove = nil
        nextMove = nil
    }

    /// The whole point where a move ends. Nil only if the bounds hold no point.
    ///
    /// The rest of the move before counts only if the pointer is still where that move put it. A pointer that stops at
    /// an edge keeps no rest, so it can leave the edge at once.
    mutating func target(
        from point: DesktopPoint, by distance: FreeModeDistance, in bounds: DesktopRect
    ) -> DesktopPoint? {
        let rest = lastMove.flatMap { $0.target == point ? $0.rest : nil } ?? .zero
        let wanted = DesktopPoint(x: point.x + rest.x + distance.x, y: point.y + rest.y + distance.y)
        let reachable = DesktopPoint(
            x: min(max(wanted.x, bounds.x), bounds.maxX.nextDown),
            y: min(max(wanted.y, bounds.y), bounds.maxY.nextDown))
        guard let target = bounds.wholePoint(nearest: reachable) else { return nil }
        nextMove = WholeMove(target: target, rest: FreeModeDistance(
            x: wanted.x == reachable.x ? wanted.x - target.x : 0,
            y: wanted.y == reachable.y ? wanted.y - target.y : 0))
        return target
    }

    /// The pointer has arrived.
    mutating func confirmMove() {
        lastMove = nextMove ?? lastMove
        nextMove = nil
    }
}

/// The time from one step to the next.
private struct StepClock: Sendable {
    /// A longer time counts as this much. So nothing jumps after a moment in which the Mac was busy.
    private static let longestStep: UInt64 = 50_000_000

    private var start: UInt64?
    /// Time from before a pause.
    private var kept: UInt64 = 0

    mutating func start(at now: UInt64) { start = start ?? now }

    mutating func pause(at now: UInt64) {
        kept = elapsed(at: now)
        start = nil
    }

    /// The seconds since the last step. None while the clock stands still.
    mutating func lap(at now: UInt64) -> Double {
        guard start != nil else { return 0 }
        defer { (start, kept) = (now, 0) }
        return Double(elapsed(at: now)) / 1_000_000_000
    }

    private func elapsed(at now: UInt64) -> UInt64 {
        min(Self.longestStep, kept + (start.map { now > $0 ? now - $0 : 0 } ?? 0))
    }
}
