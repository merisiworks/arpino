/// A value identifying the presentation that issued a practice attempt.
public struct PracticeAttemptStamp: Equatable, Hashable, Sendable {
    public let lessonGeneration: UInt64
    public let stageGeneration: UInt64
    public let displayGeneration: UInt64
    public let desktopContextGeneration: UInt64
    public let targetGeneration: UInt64
    public let presentationGeneration: UInt64

    public init(
        lessonGeneration: UInt64,
        stageGeneration: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        targetGeneration: UInt64,
        presentationGeneration: UInt64
    ) {
        self.lessonGeneration = lessonGeneration
        self.stageGeneration = stageGeneration
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
        self.targetGeneration = targetGeneration
        self.presentationGeneration = presentationGeneration
    }

    public func isFreshSuccessor(of previous: PracticeAttemptStamp) -> Bool {
        lessonGeneration == previous.lessonGeneration &&
            stageGeneration == previous.stageGeneration &&
            displayGeneration == previous.displayGeneration &&
            desktopContextGeneration == previous.desktopContextGeneration &&
            targetGeneration > previous.targetGeneration &&
            presentationGeneration > previous.presentationGeneration
    }
}

public enum PracticeTargetingRoute: Equatable, Sendable {
    case threeKey
    case earlyAction
    case nudge
}

public enum PracticeResolution: Equatable, Sendable {
    case selectionCancelled
    case target(point: NormalizedGridPoint, route: PracticeTargetingRoute, intent: PointerPreviewIntent)
    case freeMovementStopped(point: NormalizedGridPoint)
    case scrollStopped(point: NormalizedGridPoint)
    /// The pretend parcel was put down here after a separate pickup, visible
    /// carried travel, and a separate drop edge.
    case parcelDropped(point: NormalizedGridPoint)
    case continuous(ContinuousPreviewState)
    case modalConfirmed(point: NormalizedGridPoint)
}

public enum PracticeExpectation: Equatable, Sendable {
    case selectionCancelled
    case target(region: NormalizedGridRect, route: PracticeTargetingRoute?, intent: PointerPreviewIntent?)
    case freeMovementTarget(region: NormalizedGridRect)
    case scrollTarget(PracticeScrollGoal)
    case dragDrop(PracticeDragGoal)
    case continuous(ContinuousPreviewState)
    case pauseAndResume
    /// A pretend held item shown carried on the stage. No resolution matches
    /// it: only AppRuntime's observation of the app's actual Emergency
    /// Release & Pause command on this visible stage completes the lesson.
    case emergencyRelease(item: NormalizedGridRect)
    case modalConfirm(region: NormalizedGridRect)
}

public enum PracticeTargetMatch: Equatable, Sendable {
    case correct
    case wrong
    case unrelated
}

/// One local parcel pickup spot and a distinct drop destination. Both are
/// Practice-only regions; neither identifies a native pointer location.
public struct PracticeDragGoal: Equatable, Sendable {
    public let source: NormalizedGridRect
    public let destination: NormalizedGridRect

    public init(source: NormalizedGridRect, destination: NormalizedGridRect) {
        self.source = source
        self.destination = destination
    }

    public var sourceCentre: NormalizedGridPoint {
        NormalizedGridPoint(x: source.x + source.width / 2,
                            y: source.y + source.height / 2)
    }

    /// Both regions are finite, inside the unit field and disjoint, so the
    /// parcel's resting spot can never already satisfy the destination.
    public var isValid: Bool {
        PracticeTarget.isValidRegion(source) && PracticeTarget.isValidRegion(destination) &&
            !(source.x < destination.x + destination.width &&
              source.x + source.width > destination.x &&
              source.y < destination.y + destination.height &&
              source.y + source.height > destination.y)
    }
}

/// Immutable document goal for one local scroll attempt. The item remains at
/// one content coordinate; only the viewport offset changes.
public struct PracticeScrollGoal: Equatable, Sendable {
    public let viewport: NormalizedGridRect
    public let band: NormalizedGridRect
    public let itemContentY: Double
    public let initialOffset: Double

    public init(viewport: NormalizedGridRect, band: NormalizedGridRect, itemContentY: Double,
                initialOffset: Double) {
        self.viewport = viewport
        self.band = band
        self.itemContentY = itemContentY
        self.initialOffset = initialOffset
    }

    func isValid(in viewport: NormalizedGridRect) -> Bool {
        let initialY = itemContentY - initialOffset
        return viewport.x.isFinite && viewport.y.isFinite &&
            viewport.width.isFinite && viewport.height.isFinite &&
            viewport.width > 0 && viewport.height > 0 &&
            band.x.isFinite && band.y.isFinite &&
            band.width.isFinite && band.height.isFinite &&
            band.width > 0 && band.height > 0 &&
            band.x >= viewport.x && band.y >= viewport.y &&
            band.x + band.width <= viewport.x + viewport.width &&
            band.y + band.height <= viewport.y + viewport.height &&
            itemContentY.isFinite && initialOffset.isFinite &&
            itemContentY == viewport.y + viewport.height &&
            (0...viewport.height).contains(initialOffset) &&
            initialY >= viewport.y && initialY <= viewport.y + viewport.height &&
            !(initialY >= band.y && initialY <= band.y + band.height)
    }
}

public struct PracticeTarget: Equatable, Sendable {
    public let lessonID: PracticeLessonID
    public let correctOrdinal: Int
    public let stamp: PracticeAttemptStamp
    public let expectation: PracticeExpectation

    public init(
        lessonID: PracticeLessonID,
        correctOrdinal: Int,
        stamp: PracticeAttemptStamp,
        expectation: PracticeExpectation
    ) {
        self.lessonID = lessonID
        self.correctOrdinal = correctOrdinal
        self.stamp = stamp
        self.expectation = expectation
    }

    /// Target and modal regions include their normalized edges.
    public func matching(_ resolution: PracticeResolution) -> PracticeTargetMatch {
        switch (expectation, resolution) {
        case (.selectionCancelled, .selectionCancelled):
            return .correct

        case let (.freeMovementTarget(region), .freeMovementStopped(point)):
            guard Self.isValid(point), Self.isValid(region) else { return .unrelated }
            return Self.contains(point, in: region) ? .correct : .wrong

        case let (.scrollTarget(goal), .scrollStopped(point)):
            guard Self.isValid(point), goal.isValid(in: goal.viewport)
            else { return .unrelated }
            return Self.contains(point, in: goal.band) ? .correct : .wrong

        case let (.dragDrop(goal), .parcelDropped(point)):
            guard Self.isValid(point), goal.isValid else { return .unrelated }
            return Self.contains(point, in: goal.destination) ? .correct : .wrong

        case let (.continuous(expected), .continuous(actual)):
            return expected == actual ? .correct : .wrong

        case let (.target(region, expectedRoute, expectedIntent), .target(point, route, intent)):
            return match(
                point: point,
                in: region,
                route: route,
                expectedRoute: expectedRoute,
                intent: intent,
                expectedIntent: expectedIntent
            )

        case let (.modalConfirm(region), .modalConfirmed(point)):
            guard Self.isValid(point), Self.isValid(region) else { return .unrelated }
            return Self.contains(point, in: region) ? .correct : .wrong

        default:
            return .unrelated
        }
    }

    public func reissued(with stamp: PracticeAttemptStamp) -> PracticeTarget? {
        guard stamp.isFreshSuccessor(of: self.stamp) else { return nil }
        return PracticeTarget(
            lessonID: lessonID,
            correctOrdinal: correctOrdinal,
            stamp: stamp,
            expectation: expectation
        )
    }

    /// A retry request already carries the next target generation. The
    /// presentation authority may reserve a later generation than the pure
    /// engine predicted, so only that one field may advance further.
    public func reissuedForReservedPresentation(
        with stamp: PracticeAttemptStamp
    ) -> PracticeTarget? {
        guard stamp.lessonGeneration == self.stamp.lessonGeneration,
              stamp.stageGeneration == self.stamp.stageGeneration,
              stamp.displayGeneration == self.stamp.displayGeneration,
              stamp.desktopContextGeneration == self.stamp.desktopContextGeneration,
              stamp.targetGeneration == self.stamp.targetGeneration,
              stamp.presentationGeneration >= self.stamp.presentationGeneration
        else { return nil }
        return PracticeTarget(
            lessonID: lessonID, correctOrdinal: correctOrdinal,
            stamp: stamp, expectation: expectation)
    }

    private func match(
        point: NormalizedGridPoint,
        in region: NormalizedGridRect,
        route: PracticeTargetingRoute,
        expectedRoute: PracticeTargetingRoute?,
        intent: PointerPreviewIntent,
        expectedIntent: PointerPreviewIntent?
    ) -> PracticeTargetMatch {
        guard Self.isValid(point), Self.isValid(region) else { return .unrelated }
        guard Self.contains(point, in: region),
              expectedRoute == nil || expectedRoute == route,
              expectedIntent == nil || expectedIntent == intent else { return .wrong }
        return .correct
    }

    private static func contains(_ point: NormalizedGridPoint, in region: NormalizedGridRect) -> Bool {
        point.x >= region.x && point.x <= region.x + region.width &&
            point.y >= region.y && point.y <= region.y + region.height
    }

    private static func isValid(_ point: NormalizedGridPoint) -> Bool {
        point.x.isFinite && point.y.isFinite &&
            (0...1).contains(point.x) && (0...1).contains(point.y)
    }

    static func isValidRegion(_ region: NormalizedGridRect) -> Bool { isValid(region) }

    private static func isValid(_ region: NormalizedGridRect) -> Bool {
        region.x.isFinite && region.y.isFinite && region.width.isFinite && region.height.isFinite &&
            region.x >= 0 && region.y >= 0 && region.width > 0 && region.height > 0 &&
            region.x + region.width <= 1 && region.y + region.height <= 1
    }
}

public struct PracticeTargetLayout: Equatable, Sendable {
    public let safeRegion: NormalizedGridRect
    public let reservedRegions: [NormalizedGridRect]
    public let targetWidth: Double
    public let targetHeight: Double

    public init(
        safeRegion: NormalizedGridRect,
        reservedRegions: [NormalizedGridRect],
        targetWidth: Double,
        targetHeight: Double
    ) {
        self.safeRegion = safeRegion
        self.reservedRegions = reservedRegions
        self.targetWidth = targetWidth
        self.targetHeight = targetHeight
    }
}

public enum PracticeTargetGenerator {
    private static let maximumReservedRegionCount = 16
    private static let maximumCandidateCount = 64

    public static func make(
        lessonID: PracticeLessonID,
        correctOrdinal: Int,
        seed: UInt64,
        layout: PracticeTargetLayout,
        stamp: PracticeAttemptStamp
    ) -> PracticeTarget? {
        guard correctOrdinal >= 0, isValid(layout) else { return nil }

        let expectation: PracticeExpectation
        switch lessonID {
        case .activationEscape:
            expectation = .selectionCancelled
        case .firstSimulatedTarget, .basicTargeting:
            guard let region = makeRegion(lessonID: lessonID, correctOrdinal: correctOrdinal, seed: seed, layout: layout) else { return nil }
            expectation = .target(region: region, route: .threeKey, intent: nil)
        case .earlyAction:
            guard let region = makeEarlyActionRegion(correctOrdinal: correctOrdinal, seed: seed, layout: layout) else { return nil }
            expectation = .target(region: region, route: .earlyAction, intent: nil)
        case .actionChoice:
            guard let region = makeRegion(lessonID: lessonID, correctOrdinal: correctOrdinal, seed: seed, layout: layout) else { return nil }
            expectation = .target(
                region: region,
                route: .threeKey,
                intent: actionChoiceIntent(for: correctOrdinal)
            )
        case .nudge:
            guard let region = makeRegion(lessonID: lessonID, correctOrdinal: correctOrdinal, seed: seed, layout: layout) else { return nil }
            expectation = .target(region: region, route: .nudge, intent: nil)
        case .freeMovement:
            guard let region = makeFreeMovementRegion(
                correctOrdinal: correctOrdinal, seed: seed, layout: layout)
            else { return nil }
            expectation = .freeMovementTarget(region: region)
        case .scroll:
            guard let goal = makeScrollGoal(
                correctOrdinal: correctOrdinal, seed: seed, layout: layout)
            else { return nil }
            expectation = .scrollTarget(goal)
        case .dragDrop:
            guard let goal = makeDragGoal(
                correctOrdinal: correctOrdinal, seed: seed, layout: layout)
            else { return nil }
            expectation = .dragDrop(goal)
        case .continuous:
            guard let region = makeContinuousRegion(
                correctOrdinal: correctOrdinal, seed: seed, layout: layout)
            else { return nil }
            expectation = .target(region: region, route: .threeKey, intent: nil)
        case .pause:
            expectation = .pauseAndResume
        case .emergencyRelease:
            guard let item = makeRegion(lessonID: lessonID, correctOrdinal: correctOrdinal, seed: seed, layout: layout) else { return nil }
            expectation = .emergencyRelease(item: item)
        case .modalPreviewConfirm:
            guard let region = makeRegion(lessonID: lessonID, correctOrdinal: correctOrdinal, seed: seed, layout: layout) else { return nil }
            expectation = .modalConfirm(region: region)
        }

        return PracticeTarget(
            lessonID: lessonID,
            correctOrdinal: correctOrdinal,
            stamp: stamp,
            expectation: expectation
        )
    }

    private static func makeRegion(
        lessonID: PracticeLessonID,
        correctOrdinal: Int,
        seed: UInt64,
        layout: PracticeTargetLayout
    ) -> NormalizedGridRect? {
        let horizontalRange = layout.safeRegion.width - layout.targetWidth
        let verticalRange = layout.safeRegion.height - layout.targetHeight
        var generator = SplitMix64(
            seed: seed ^ stableLessonDiscriminator(for: lessonID) ^ (UInt64(correctOrdinal) &* 0x9E3779B97F4A7C15)
        )

        for _ in 0..<maximumCandidateCount {
            let x = layout.safeRegion.x + (generator.nextUnitInterval() * horizontalRange)
            let y = layout.safeRegion.y + (generator.nextUnitInterval() * verticalRange)
            let candidate = NormalizedGridRect(x: x, y: y, width: layout.targetWidth, height: layout.targetHeight)
            guard candidate.x + candidate.width <= layout.safeRegion.x + layout.safeRegion.width,
                  candidate.y + candidate.height <= layout.safeRegion.y + layout.safeRegion.height else { continue }
            if !layout.reservedRegions.contains(where: { overlaps(candidate, $0) }) {
                return candidate
            }
        }
        return nil
    }

    /// Separate reachable destinations ensure that repeating the last spot
    /// cannot accidentally satisfy the fresh continuous target.
    private static func makeContinuousRegion(
        correctOrdinal: Int, seed: UInt64, layout: PracticeTargetLayout
    ) -> NormalizedGridRect? {
        let safe = layout.safeRegion
        let centres: [(Double, Double)] = [
            (0.15, 0.15), (0.85, 0.15), (0.15, 0.85),
            (0.85, 0.85), (0.50, 0.50),
        ]
        guard correctOrdinal < centres.count,
              layout.targetWidth <= safe.width * 0.2,
              layout.targetHeight <= safe.height * 0.2
        else { return nil }
        let centre = centres[(Int(seed % UInt64(centres.count)) + correctOrdinal) % centres.count]
        let region = NormalizedGridRect(
            x: safe.x + safe.width * centre.0 - layout.targetWidth / 2,
            y: safe.y + safe.height * centre.1 - layout.targetHeight / 2,
            width: layout.targetWidth, height: layout.targetHeight)
        guard region.x >= safe.x, region.y >= safe.y,
              region.x + region.width <= safe.x + safe.width,
              region.y + region.height <= safe.y + safe.height,
              !layout.reservedRegions.contains(where: { overlaps(region, $0) }),
              PracticeTargetGuide.centrePath(to: region) != nil
        else { return nil }
        return region
    }

    /// Fixed, distinct compass destinations make all five Challenge rounds
    /// reachable from the safe field centre without revealing a key answer.
    private static func makeFreeMovementRegion(
        correctOrdinal: Int, seed: UInt64, layout: PracticeTargetLayout
    ) -> NormalizedGridRect? {
        let positions: [(Double, Double)] = [
            (0.78, 0.5), (0.78, 0.78), (0.5, 0.78), (0.22, 0.78),
            (0.22, 0.5), (0.22, 0.22), (0.5, 0.22), (0.78, 0.22),
        ]
        let safe = layout.safeRegion
        let start = NormalizedGridPoint(x: safe.x + safe.width / 2,
                                        y: safe.y + safe.height / 2)
        let candidates = positions.compactMap { x, y -> NormalizedGridRect? in
            let centreX = safe.x + safe.width * x
            let centreY = safe.y + safe.height * y
            let region = NormalizedGridRect(
                x: centreX - layout.targetWidth / 2,
                y: centreY - layout.targetHeight / 2,
                width: layout.targetWidth, height: layout.targetHeight)
            guard region.x >= safe.x, region.y >= safe.y,
                  region.x + region.width <= safe.x + safe.width,
                  region.y + region.height <= safe.y + safe.height,
                  !layout.reservedRegions.contains(where: { overlaps(region, $0) }),
                  !(start.x >= region.x && start.x <= region.x + region.width &&
                    start.y >= region.y && start.y <= region.y + region.height)
            else { return nil }
            return region
        }
        guard candidates.count >= 5 else { return nil }
        let offset = Int(seed % UInt64(candidates.count))
        return candidates[(offset + correctOrdinal % candidates.count) % candidates.count]
    }

    /// Five distinct destination bands alternate which side of the item
    /// starts visible. The learner must scroll both down and up across a run.
    private static func makeScrollGoal(
        correctOrdinal: Int, seed: UInt64, layout: PracticeTargetLayout
    ) -> PracticeScrollGoal? {
        let safe = layout.safeRegion
        guard layout.targetHeight <= safe.height * 0.3 else { return nil }
        let centres: [Double] = [0.40, 0.45, 0.50, 0.55, 0.60]
        let fraction = centres[(Int(seed % 5) + correctOrdinal % 5) % 5]
        let centre = safe.y + safe.height * fraction
        let band = NormalizedGridRect(
            x: safe.x + safe.width * 0.15,
            y: centre - layout.targetHeight / 2,
            width: safe.width * 0.70, height: layout.targetHeight)
        let initialY = centre + (correctOrdinal.isMultiple(of: 2) ? 0.32 : -0.32) * safe.height
        let goal = PracticeScrollGoal(
            viewport: safe, band: band, itemContentY: safe.y + safe.height,
            initialOffset: safe.y + safe.height - initialY)
        guard goal.isValid(in: safe),
              !layout.reservedRegions.contains(where: { overlaps(band, $0) })
        else { return nil }
        return goal
    }

    /// Five fixed, distinct pickup/drop pairs across the safe field. Each
    /// region holds a reachable three-key spot at its centre, and the parcel
    /// never starts inside its destination.
    private static func makeDragGoal(
        correctOrdinal: Int, seed: UInt64, layout: PracticeTargetLayout
    ) -> PracticeDragGoal? {
        let safe = layout.safeRegion
        guard layout.targetWidth <= safe.width * 0.25,
              layout.targetHeight <= safe.height * 0.25
        else { return nil }
        let pairs: [((Double, Double), (Double, Double))] = [
            ((0.18, 0.25), (0.82, 0.75)),
            ((0.82, 0.25), (0.18, 0.75)),
            ((0.50, 0.18), (0.50, 0.82)),
            ((0.18, 0.75), (0.82, 0.25)),
            ((0.82, 0.50), (0.18, 0.50)),
        ]
        let pair = pairs[(Int(seed % UInt64(pairs.count)) + correctOrdinal % pairs.count)
            % pairs.count]
        func region(_ centre: (Double, Double)) -> NormalizedGridRect? {
            let region = NormalizedGridRect(
                x: safe.x + safe.width * centre.0 - layout.targetWidth / 2,
                y: safe.y + safe.height * centre.1 - layout.targetHeight / 2,
                width: layout.targetWidth, height: layout.targetHeight)
            guard region.x >= safe.x, region.y >= safe.y,
                  region.x + region.width <= safe.x + safe.width,
                  region.y + region.height <= safe.y + safe.height,
                  !layout.reservedRegions.contains(where: { overlaps(region, $0) }),
                  let path = PracticeTargetGuide.centrePath(to: region),
                  PracticeTargetGuide.selectsInside(path, region: region)
            else { return nil }
            return region
        }
        guard let source = region(pair.0), let destination = region(pair.1)
        else { return nil }
        let goal = PracticeDragGoal(source: source, destination: destination)
        return goal.isValid ? goal : nil
    }

    /// Each Challenge ordinal asks for a distinct, non-default preview choice.
    /// Move and drag here are semantic selections, never pointer effects.
    private static func actionChoiceIntent(for ordinal: Int) -> PointerPreviewIntent {
        switch ordinal % 5 {
        case 0: .move
        case 1: .click(button: .secondary, clickCount: .one)
        case 2: .click(button: .primary, clickCount: .two)
        case 3: .drag(button: .secondary)
        default: .click(button: .middle, clickCount: .three)
        }
    }

    /// Centres the target on one production cell centre an early action can
    /// reach (row key, column key, then the action key). The region never
    /// holds a full-grid or row centre, so fewer keys cannot score. Every cell
    /// is tried once in a seeded order; nil means the layout admits none.
    private static func makeEarlyActionRegion(
        correctOrdinal: Int,
        seed: UInt64,
        layout: PracticeTargetLayout
    ) -> NormalizedGridRect? {
        let cells = PracticeEarlyActionGeometry.cells
        guard !cells.isEmpty else { return nil }
        var generator = SplitMix64(
            seed: seed ^ stableLessonDiscriminator(for: .earlyAction) ^ (UInt64(correctOrdinal) &* 0x9E3779B97F4A7C15)
        )
        let count = UInt64(cells.count)
        let start = generator.next() % count
        // An odd stride is coprime with the 256 display cells.
        let stride = (generator.next() % (count / 2)) * 2 + 1
        let safe = layout.safeRegion
        for step in 0..<count {
            let centre = cells[Int((start &+ step &* stride) % count)].centre
            let x = min(max(centre.x - layout.targetWidth / 2, safe.x), safe.x + safe.width - layout.targetWidth)
            let y = min(max(centre.y - layout.targetHeight / 2, safe.y), safe.y + safe.height - layout.targetHeight)
            let candidate = NormalizedGridRect(x: x, y: y, width: layout.targetWidth, height: layout.targetHeight)
            guard candidate.x >= safe.x, candidate.y >= safe.y,
                  candidate.x + candidate.width <= safe.x + safe.width,
                  candidate.y + candidate.height <= safe.y + safe.height,
                  PracticeEarlyActionGeometry.contains(centre, in: candidate),
                  !PracticeEarlyActionGeometry.admitsShallowAction(candidate),
                  !layout.reservedRegions.contains(where: { overlaps(candidate, $0) })
            else { continue }
            return candidate
        }
        return nil
    }

    private static func isValid(_ layout: PracticeTargetLayout) -> Bool {
        guard layout.reservedRegions.count <= maximumReservedRegionCount,
              isValid(region: layout.safeRegion),
              layout.targetWidth.isFinite,
              layout.targetHeight.isFinite,
              layout.targetWidth > 0,
              layout.targetHeight > 0,
              layout.targetWidth <= layout.safeRegion.width,
              layout.targetHeight <= layout.safeRegion.height else { return false }
        return layout.reservedRegions.allSatisfy { isValid(region: $0) }
    }

    private static func isValid(region: NormalizedGridRect) -> Bool {
        region.x.isFinite && region.y.isFinite && region.width.isFinite && region.height.isFinite &&
            region.x >= 0 && region.y >= 0 && region.width > 0 && region.height > 0 &&
            region.x + region.width <= 1 && region.y + region.height <= 1
    }

    private static func overlaps(_ lhs: NormalizedGridRect, _ rhs: NormalizedGridRect) -> Bool {
        lhs.x < rhs.x + rhs.width && lhs.x + lhs.width > rhs.x &&
            lhs.y < rhs.y + rhs.height && lhs.y + lhs.height > rhs.y
    }

    private static func stableLessonDiscriminator(for lessonID: PracticeLessonID) -> UInt64 {
        switch lessonID {
        case .activationEscape: return 1
        case .firstSimulatedTarget: return 2
        case .basicTargeting: return 3
        case .earlyAction: return 4
        case .actionChoice: return 5
        case .nudge: return 6
        case .freeMovement: return 7
        case .scroll: return 8
        case .dragDrop: return 9
        case .continuous: return 10
        case .pause: return 11
        case .emergencyRelease: return 12
        case .modalPreviewConfirm: return 13
        }
    }
}

/// Points the production display grid acts on before a spot key, derived
/// from the same reducer the overlay uses.
public enum PracticeEarlyActionGeometry {
    public struct Cell: Equatable, Sendable {
        public let row: Int
        public let column: Int
        public let rowKey: String
        public let columnKey: String
        public let centre: NormalizedGridPoint
    }

    private static let keys = GridInteractionConfiguration.macOSDefault
        .physicalKeyMatrix.flatMap { $0 }
    private static let resolution = GridResolution.display

    /// Every display cell in row-major order.
    public static let cells: [Cell] = {
        guard keys.count >= max(resolution.rows, resolution.columns) else { return [] }
        return (0..<resolution.rows).flatMap { row in
            (0..<resolution.columns).compactMap { column -> Cell? in
                var reducer = GridSelectionReducer(resolution: resolution)
                guard reducer.select(keys[row]), reducer.select(keys[column]),
                      reducer.snapshot.stage == .cellSelected,
                      let centre = reducer.snapshot.reticle else { return nil }
                return Cell(row: row, column: column, rowKey: keys[row],
                            columnKey: keys[column], centre: centre)
            }
        }
    }()

    /// Where an action with no grid key or with only a row key lands.
    public static let shallowCentres: [NormalizedGridPoint] = {
        var points = [NormalizedGridPoint(x: 0.5, y: 0.5)]
        for row in 0..<min(resolution.rows, keys.count) {
            var reducer = GridSelectionReducer(resolution: resolution)
            if reducer.select(keys[row]), let centre = reducer.snapshot.reticle {
                points.append(centre)
            }
        }
        return points
    }()

    /// Cells whose centre lies in `region`, nearest its centre first.
    public static func cells(in region: NormalizedGridRect) -> [Cell] {
        let x = region.x + region.width / 2
        let y = region.y + region.height / 2
        return cells.filter { contains($0.centre, in: region) }
            .sorted { lhs, rhs in
                let left = (lhs.centre.x - x) * (lhs.centre.x - x) + (lhs.centre.y - y) * (lhs.centre.y - y)
                let right = (rhs.centre.x - x) * (rhs.centre.x - x) + (rhs.centre.y - y) * (rhs.centre.y - y)
                return left != right ? left < right : (lhs.row, lhs.column) < (rhs.row, rhs.column)
            }
    }

    public static func admitsShallowAction(_ region: NormalizedGridRect) -> Bool {
        shallowCentres.contains { contains($0, in: region) }
    }

    /// Inclusive, as `PracticeTarget.matching` scores it.
    static func contains(_ point: NormalizedGridPoint, in region: NormalizedGridRect) -> Bool {
        point.x >= region.x && point.x <= region.x + region.width &&
            point.y >= region.y && point.y <= region.y + region.height
    }
}

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }

    mutating func nextUnitInterval() -> Double {
        Double(next() >> 11) / 9_007_199_254_740_992
    }
}
