public struct DesktopPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var isFinite: Bool {
        x.isFinite && y.isFinite
    }
}

/// Resolves a personal pointer target to a whole desktop point inside the
/// same display. Native receipts bind to this exact emitted coordinate.
public enum WholePointPointerTarget {
    public static func resolve(_ point: DesktopPoint, in frame: DesktopRect) -> DesktopPoint? {
        guard point.isFinite, frame.isFiniteAndPositive, frame.contains(point) else { return nil }
        func axis(_ value: Double, minimum: Double, maximum: Double) -> Double? {
            let lower = minimum.rounded(.up)
            let upper = maximum.rounded(.up) - 1
            guard lower.isFinite, upper.isFinite, lower <= upper else { return nil }
            return min(max(value.rounded(.toNearestOrAwayFromZero), lower), upper)
        }
        guard let x = axis(point.x, minimum: frame.x, maximum: frame.maxX),
              let y = axis(point.y, minimum: frame.y, maximum: frame.maxY)
        else { return nil }
        return DesktopPoint(x: x, y: y)
    }
}

public struct DesktopRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public var isFiniteAndPositive: Bool {
        x.isFinite
            && y.isFinite
            && width.isFinite
            && height.isFinite
            && width > 0
            && height > 0
            && maxX.isFinite
            && maxY.isFinite
            && maxX > x
            && maxY > y
    }

    public func contains(_ point: DesktopPoint) -> Bool {
        isFiniteAndPositive
            && point.isFinite
            && point.x >= x
            && point.y >= y
            && point.x < maxX
            && point.y < maxY
    }

    public func intersection(_ other: DesktopRect) -> DesktopRect? {
        guard isFiniteAndPositive, other.isFiniteAndPositive else { return nil }
        let intersectionX = max(x, other.x)
        let intersectionY = max(y, other.y)
        let intersectionMaxX = min(maxX, other.maxX)
        let intersectionMaxY = min(maxY, other.maxY)
        guard
            intersectionMaxX > intersectionX,
            intersectionMaxY > intersectionY
        else {
            return nil
        }
        return DesktopRect(
            x: intersectionX,
            y: intersectionY,
            width: intersectionMaxX - intersectionX,
            height: intersectionMaxY - intersectionY
        )
    }

    public func insetBy(dx: Double, dy: Double) -> DesktopRect {
        DesktopRect(
            x: x + dx,
            y: y + dy,
            width: width - 2 * dx,
            height: height - 2 * dy
        )
    }
}

public struct DisplayGeometryStamp: Equatable, Sendable {
    public let screenFrame: DesktopRect
    public let backingScaleFactor: Double

    public init?(
        screenFrame: DesktopRect,
        backingScaleFactor: Double
    ) {
        guard
            screenFrame.isFiniteAndPositive,
            backingScaleFactor.isFinite,
            backingScaleFactor > 0
        else {
            return nil
        }
        self.screenFrame = screenFrame
        self.backingScaleFactor = backingScaleFactor
    }
}

public enum OverlayGeometry {
    // Rendering and target projection share the full target area. Keep visual
    // badge/status padding independent from the actionable grid geometry.
    public static let fieldInset = 0.0
    // Preserve the existing small-field rejection independently of decoration.
    public static let minimumFieldDimension = 36.0
}

public enum DisplayRotation: Int, Equatable, Sendable {
    case degrees0 = 0
    case degrees90 = 90
    case degrees180 = 180
    case degrees270 = 270
}

public struct DisplayDescriptor: Equatable, Sendable {
    public let id: UInt32
    public let frame: DesktopRect
    public let activeFrame: DesktopRect
    public let screenFrame: DesktopRect
    public let scaleFactor: Double
    public let rotation: DisplayRotation
    public let mirrorGroupID: UInt64?

    public init(
        id: UInt32,
        frame: DesktopRect,
        activeFrame: DesktopRect? = nil,
        screenFrame: DesktopRect? = nil,
        scaleFactor: Double = 1,
        rotation: DisplayRotation = .degrees0,
        mirrorGroupID: UInt64? = nil
    ) {
        self.id = id
        self.frame = frame
        self.activeFrame = activeFrame ?? frame
        self.screenFrame = screenFrame ?? frame
        self.scaleFactor = scaleFactor
        self.rotation = rotation
        self.mirrorGroupID = mirrorGroupID
    }

    public var effectiveActiveFrame: DesktopRect? {
        frame.intersection(activeFrame)
    }

    public var displayGeometryStamp: DisplayGeometryStamp? {
        DisplayGeometryStamp(
            screenFrame: screenFrame,
            backingScaleFactor: scaleFactor
        )
    }

    public var projectionFrame: DesktopRect? {
        guard let effectiveActiveFrame,
            effectiveActiveFrame.width > OverlayGeometry.minimumFieldDimension,
            effectiveActiveFrame.height > OverlayGeometry.minimumFieldDimension
        else { return nil }
        let projectionFrame = effectiveActiveFrame.insetBy(
            dx: OverlayGeometry.fieldInset,
            dy: OverlayGeometry.fieldInset
        )
        return projectionFrame.isFiniteAndPositive ? projectionFrame : nil
    }

    public var isValid: Bool {
        frame.isFiniteAndPositive
            && activeFrame.isFiniteAndPositive
            && screenFrame.isFiniteAndPositive
            && scaleFactor.isFinite
            && scaleFactor > 0
            && projectionFrame != nil
    }

    public func projectedDesktopPoint(
        at normalizedPoint: NormalizedGridPoint
    ) -> DesktopPoint? {
        guard
            isValid,
            normalizedPoint.x.isFinite,
            normalizedPoint.y.isFinite,
            let projectionFrame
        else {
            return nil
        }
        let x = normalizedPoint.x.clampedToUnitInterval
        let y = normalizedPoint.y.clampedToUnitInterval
        return DesktopPoint(
            x: projectionFrame.interiorCoordinate(onX: x),
            y: projectionFrame.interiorCoordinate(onY: y)
        )
    }

    public func normalizedPoint(for desktopPoint: DesktopPoint) -> NormalizedGridPoint? {
        guard isValid, desktopPoint.isFinite, let projectionFrame else { return nil }
        return NormalizedGridPoint(
            x: ((desktopPoint.x - projectionFrame.x) / projectionFrame.width)
                .clampedToUnitInterval,
            y: ((desktopPoint.y - projectionFrame.y) / projectionFrame.height)
                .clampedToUnitInterval
        )
    }

    public func desktopPoint(at normalizedPoint: NormalizedGridPoint) -> DesktopPoint {
        // Compatibility seam for the current preview runtime. Validating callers
        // use projectedDesktopPoint(at:) and reject nil before effect creation.
        let actionableFrame = frame.insetBy(
            dx: OverlayGeometry.fieldInset,
            dy: OverlayGeometry.fieldInset
        )
        return DesktopPoint(
            x: actionableFrame.x + normalizedPoint.x * actionableFrame.width,
            y: actionableFrame.y + normalizedPoint.y * actionableFrame.height
        )
    }
}

public enum DisplayCycleDirection: Equatable, Sendable {
    case next
    case previous
}

public enum OverlayScope: Hashable, Sendable {
    case pointerSelectedDisplay
    case activeWindow
}

public struct DisplayViewport: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init?(
        x: Double,
        y: Double,
        width: Double,
        height: Double
    ) {
        let maxX = x + width
        let maxY = y + height
        guard
            x.isFinite,
            y.isFinite,
            width.isFinite,
            height.isFinite,
            maxX.isFinite,
            maxY.isFinite,
            x >= 0,
            y >= 0,
            width > 0,
            height > 0,
            maxX <= 1,
            maxY <= 1
        else {
            return nil
        }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = DisplayViewport(
        uncheckedX: 0,
        y: 0,
        width: 1,
        height: 1
    )

    private init(
        uncheckedX x: Double,
        y: Double,
        width: Double,
        height: Double
    ) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct ActiveWindowGeometryIdentity: Equatable, Hashable, Sendable {
    private let rawValue: UInt64

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }
}

public enum ActiveWindowGeometryState: Equatable, Sendable {
    case eligible
    case hidden
    case minimized
}

public struct ActiveWindowGeometryCandidate: Equatable, Sendable {
    public let identity: ActiveWindowGeometryIdentity
    public let generation: UInt64
    public let displayGeneration: UInt64
    public let desktopContextGeneration: UInt64
    public let state: ActiveWindowGeometryState
    public let bounds: DesktopRect?

    public init(
        identity: ActiveWindowGeometryIdentity,
        generation: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        state: ActiveWindowGeometryState,
        bounds: DesktopRect?
    ) {
        self.identity = identity
        self.generation = generation
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
        self.state = state
        self.bounds = bounds
    }
}

public enum OverlayGeometryRejection: Equatable, Sendable {
    case displayUnavailable
    case activeWindowMissing
    case staleGeometryGeneration
    case staleDisplayGeneration
    case staleDesktopContextGeneration
    case activeWindowHidden
    case activeWindowMinimized
    case activeWindowBoundsMissing
    case activeWindowBoundsInvalid
    case activeWindowOffscreen
    case activeWindowTooSmall
    case multipleDisplayRegionsUnsupported
}

public enum OverlayGeometryResolution: Equatable, Sendable {
    case resolved(ResolvedOverlayGeometry)
    case rejected(OverlayGeometryRejection)
}

public struct CoordinatedOverlayRegion: Equatable, Sendable {
    public let displayTarget: DisplayTarget
    public let display: DisplayDescriptor
    public let targetFrame: DesktopRect
    public let displayViewport: DisplayViewport
    public let windowViewport: DisplayViewport
    public let displayGeometryStamp: DisplayGeometryStamp

    fileprivate init(
        displayTarget: DisplayTarget,
        display: DisplayDescriptor,
        targetFrame: DesktopRect,
        displayViewport: DisplayViewport,
        windowViewport: DisplayViewport,
        displayGeometryStamp: DisplayGeometryStamp
    ) {
        self.displayTarget = displayTarget
        self.display = display
        self.targetFrame = targetFrame
        self.displayViewport = displayViewport
        self.windowViewport = windowViewport
        self.displayGeometryStamp = displayGeometryStamp
    }
}

public struct CoordinatedOverlayGeometry: Equatable, Sendable {
    public let generation: UInt64
    public let scope: OverlayScope
    public let windowBounds: DesktopRect
    public let regions: [CoordinatedOverlayRegion]
    public let activeWindowIdentity: ActiveWindowGeometryIdentity

    fileprivate init(
        generation: UInt64,
        windowBounds: DesktopRect,
        regions: [CoordinatedOverlayRegion],
        activeWindowIdentity: ActiveWindowGeometryIdentity
    ) {
        self.generation = generation
        scope = .activeWindow
        self.windowBounds = windowBounds
        self.regions = regions
        self.activeWindowIdentity = activeWindowIdentity
    }
}

private enum ActiveWindowGeometryResolution {
    case single(ResolvedOverlayGeometry)
    case coordinated(CoordinatedOverlayGeometry)
    case rejected(OverlayGeometryRejection)
}

public struct ResolvedOverlayGeometry: Equatable, Sendable {
    public let generation: UInt64
    public let scope: OverlayScope
    public let displayTarget: DisplayTarget
    public let display: DisplayDescriptor
    public let targetFrame: DesktopRect
    public let displayViewport: DisplayViewport
    public let activeWindowIdentity: ActiveWindowGeometryIdentity?

    fileprivate init(
        generation: UInt64,
        scope: OverlayScope,
        displayTarget: DisplayTarget,
        display: DisplayDescriptor,
        targetFrame: DesktopRect,
        displayViewport: DisplayViewport,
        activeWindowIdentity: ActiveWindowGeometryIdentity?
    ) {
        self.generation = generation
        self.scope = scope
        self.displayTarget = displayTarget
        self.display = display
        self.targetFrame = targetFrame
        self.displayViewport = displayViewport
        self.activeWindowIdentity = activeWindowIdentity
    }

    public func projectedDesktopPoint(
        at normalizedPoint: NormalizedGridPoint
    ) -> DesktopPoint? {
        guard
            normalizedPoint.x.isFinite,
            normalizedPoint.y.isFinite,
            let projectionFrame = fieldProjectionFrame
        else {
            return nil
        }
        return DesktopPoint(
            x: projectionFrame.interiorCoordinate(
                onX: normalizedPoint.x.clampedToUnitInterval
            ),
            y: projectionFrame.interiorCoordinate(
                onY: normalizedPoint.y.clampedToUnitInterval
            )
        )
    }

    public func normalizedPoint(
        for desktopPoint: DesktopPoint
    ) -> NormalizedGridPoint? {
        guard
            desktopPoint.isFinite,
            let projectionFrame = fieldProjectionFrame,
            projectionFrame.contains(desktopPoint)
        else {
            return nil
        }
        return NormalizedGridPoint(
            x: (desktopPoint.x - projectionFrame.x) / projectionFrame.width,
            y: (desktopPoint.y - projectionFrame.y) / projectionFrame.height
        )
    }

    public func nudgeAdjustment(
        from normalizedPoint: NormalizedGridPoint,
        direction: NudgeDirection,
        logicalUnits: Double
    ) -> NudgeAdjustment? {
        guard
            normalizedPoint.x.isFinite,
            normalizedPoint.y.isFinite,
            logicalUnits.isFinite,
            logicalUnits > 0
        else {
            return nil
        }
        guard let projectionFrame = fieldProjectionFrame else { return nil }
        // Normalized grid coordinates follow the Quartz screen direction:
        // increasing y moves the virtual cursor down on the rendered field.
        switch direction {
        case .up:
            return NudgeAdjustment(
                direction: direction,
                normalizedDeltaX: 0,
                normalizedDeltaY: -logicalUnits / projectionFrame.height,
                requestedLogicalUnits: logicalUnits
            )
        case .down:
            return NudgeAdjustment(
                direction: direction,
                normalizedDeltaX: 0,
                normalizedDeltaY: logicalUnits / projectionFrame.height,
                requestedLogicalUnits: logicalUnits
            )
        case .left:
            return NudgeAdjustment(
                direction: direction,
                normalizedDeltaX: -logicalUnits / projectionFrame.width,
                normalizedDeltaY: 0,
                requestedLogicalUnits: logicalUnits
            )
        case .right:
            return NudgeAdjustment(
                direction: direction,
                normalizedDeltaX: logicalUnits / projectionFrame.width,
                normalizedDeltaY: 0,
                requestedLogicalUnits: logicalUnits
            )
        }
    }

    private var fieldProjectionFrame: DesktopRect? {
        guard targetFrame.width > OverlayGeometry.minimumFieldDimension,
            targetFrame.height > OverlayGeometry.minimumFieldDimension
        else { return nil }
        let projectionFrame = targetFrame.insetBy(
            dx: OverlayGeometry.fieldInset,
            dy: OverlayGeometry.fieldInset
        )
        return projectionFrame.isFiniteAndPositive ? projectionFrame : nil
    }
}

public struct OverlayGeometryAuthority: Equatable, Sendable {
    public let generation: UInt64
    public let scope: OverlayScope
    public let activeWindowCandidate: ActiveWindowGeometryCandidate?

    private init(
        generation: UInt64,
        scope: OverlayScope,
        activeWindowCandidate: ActiveWindowGeometryCandidate?
    ) {
        self.generation = generation
        self.scope = scope
        self.activeWindowCandidate = activeWindowCandidate
    }

    public static func pointerSelectedDisplay(
        generation: UInt64
    ) -> OverlayGeometryAuthority {
        OverlayGeometryAuthority(
            generation: generation,
            scope: .pointerSelectedDisplay,
            activeWindowCandidate: nil
        )
    }

    public static func activeWindow(
        generation: UInt64,
        candidate: ActiveWindowGeometryCandidate?
    ) -> OverlayGeometryAuthority {
        OverlayGeometryAuthority(
            generation: generation,
            scope: .activeWindow,
            activeWindowCandidate: candidate
        )
    }

    public func resolve(
        in snapshot: DesktopSpaceSnapshot,
        pointerLocation: DesktopPoint?
    ) -> OverlayGeometryResolution {
        switch scope {
        case .pointerSelectedDisplay:
            guard generation == snapshot.generation else {
                return .rejected(.staleGeometryGeneration)
            }
            guard
                let display = snapshot.display(containing: pointerLocation)
            else {
                return .rejected(.displayUnavailable)
            }
            return resolve(displayID: display.id, in: snapshot)
        case .activeWindow:
            return Self.legacyResolution(
                from: resolveActiveWindow(in: snapshot)
            )
        }
    }

    func resolve(
        displayID: UInt32,
        in snapshot: DesktopSpaceSnapshot
    ) -> OverlayGeometryResolution {
        switch scope {
        case .pointerSelectedDisplay:
            guard generation == snapshot.generation else {
                return .rejected(.staleGeometryGeneration)
            }
            guard
                let target = snapshot.target(for: displayID),
                case .resolved(let display) = snapshot.resolve(target)
            else {
                return .rejected(.displayUnavailable)
            }
            return .resolved(ResolvedOverlayGeometry(
                generation: generation,
                scope: scope,
                displayTarget: target,
                display: display,
                targetFrame: display.frame,
                displayViewport: .full,
                activeWindowIdentity: nil
            ))
        case .activeWindow:
            let resolution = resolveActiveWindow(in: snapshot)
            guard case .single(let geometry) = resolution else {
                return Self.legacyResolution(from: resolution)
            }
            guard
                let requestedTarget = snapshot.target(for: displayID),
                requestedTarget.displayID == geometry.displayTarget.displayID
            else {
                return .rejected(.displayUnavailable)
            }
            return .resolved(geometry)
        }
    }

    public func accepts(
        _ geometry: ResolvedOverlayGeometry,
        in snapshot: DesktopSpaceSnapshot
    ) -> Bool {
        guard
            geometry.generation == generation,
            geometry.scope == scope,
            geometry.displayTarget.displayGeneration == snapshot.generation,
            geometry.displayTarget.desktopContextGeneration
                == snapshot.desktopContextGeneration
        else {
            return false
        }
        switch scope {
        case .pointerSelectedDisplay:
            guard generation == snapshot.generation else { return false }
            guard case .resolved(let display) = snapshot.resolve(
                geometry.displayTarget
            ) else {
                return false
            }
            return geometry.display == display
                && geometry.targetFrame == display.frame
                && geometry.displayViewport == .full
                && geometry.activeWindowIdentity == nil
        case .activeWindow:
            guard case .single(let current) = resolveActiveWindow(
                in: snapshot
            ) else {
                return false
            }
            return current == geometry
        }
    }

    public func coordinatedActiveWindowGeometry(
        in snapshot: DesktopSpaceSnapshot
    ) -> CoordinatedOverlayGeometry? {
        guard
            scope == .activeWindow,
            case .coordinated(let geometry) = resolveActiveWindow(in: snapshot)
        else {
            return nil
        }
        return geometry
    }

    public func accepts(
        _ geometry: CoordinatedOverlayGeometry,
        in snapshot: DesktopSpaceSnapshot
    ) -> Bool {
        coordinatedActiveWindowGeometry(in: snapshot) == geometry
    }

    private func resolveActiveWindow(
        in snapshot: DesktopSpaceSnapshot
    ) -> ActiveWindowGeometryResolution {
        guard let candidate = activeWindowCandidate else {
            return .rejected(.activeWindowMissing)
        }
        guard candidate.generation == generation else {
            return .rejected(.staleGeometryGeneration)
        }
        guard candidate.displayGeneration == snapshot.generation else {
            return .rejected(.staleDisplayGeneration)
        }
        guard
            candidate.desktopContextGeneration
                == snapshot.desktopContextGeneration
        else {
            return .rejected(.staleDesktopContextGeneration)
        }
        switch candidate.state {
        case .eligible:
            break
        case .hidden:
            return .rejected(.activeWindowHidden)
        case .minimized:
            return .rejected(.activeWindowMinimized)
        }
        guard let bounds = candidate.bounds else {
            return .rejected(.activeWindowBoundsMissing)
        }
        guard bounds.isFiniteAndPositive else {
            return .rejected(.activeWindowBoundsInvalid)
        }

        let intersections = snapshot.logicalDisplays.compactMap { display in
            bounds.intersection(display.frame).map { (display, $0) }
        }
        guard !intersections.isEmpty else {
            return .rejected(.activeWindowOffscreen)
        }
        guard !Self.hasOverlappingRegions(intersections.map(\.1)) else {
            return .rejected(.multipleDisplayRegionsUnsupported)
        }
        guard intersections.allSatisfy({ _, targetFrame in
            targetFrame.width > OverlayGeometry.minimumFieldDimension
                && targetFrame.height > OverlayGeometry.minimumFieldDimension
        }) else {
            return .rejected(.activeWindowTooSmall)
        }

        let regions: [CoordinatedOverlayRegion] = intersections.compactMap {
            display, targetFrame in
            guard
                let displayViewport = Self.viewport(
                    for: targetFrame,
                    in: display.frame
                ),
                let windowViewport = Self.viewport(
                    for: targetFrame,
                    in: bounds
                ),
                let displayGeometryStamp = display.displayGeometryStamp
            else {
                return nil
            }
            return CoordinatedOverlayRegion(
                displayTarget: DisplayTarget(
                    displayID: display.id,
                    displayGeneration: snapshot.generation,
                    desktopContextGeneration:
                        snapshot.desktopContextGeneration
                ),
                display: display,
                targetFrame: targetFrame,
                displayViewport: displayViewport,
                windowViewport: windowViewport,
                displayGeometryStamp: displayGeometryStamp
            )
        }
        guard regions.count == intersections.count else {
            return .rejected(.displayUnavailable)
        }

        if regions.count == 1 {
            let region = regions[0]
            return .single(ResolvedOverlayGeometry(
                generation: generation,
                scope: scope,
                displayTarget: region.displayTarget,
                display: region.display,
                targetFrame: region.targetFrame,
                displayViewport: region.displayViewport,
                activeWindowIdentity: candidate.identity
            ))
        }
        return .coordinated(CoordinatedOverlayGeometry(
            generation: generation,
            windowBounds: bounds,
            regions: regions,
            activeWindowIdentity: candidate.identity
        ))
    }

    private static func legacyResolution(
        from resolution: ActiveWindowGeometryResolution
    ) -> OverlayGeometryResolution {
        switch resolution {
        case .single(let geometry):
            return .resolved(geometry)
        case .coordinated:
            return .rejected(.multipleDisplayRegionsUnsupported)
        case .rejected(let rejection):
            return .rejected(rejection)
        }
    }

    private static func hasOverlappingRegions(
        _ regions: [DesktopRect]
    ) -> Bool {
        guard regions.count > 1 else { return false }
        for firstIndex in 0..<(regions.count - 1) {
            for secondIndex in (firstIndex + 1)..<regions.count where
                regions[firstIndex].intersection(regions[secondIndex]) != nil
            {
                return true
            }
        }
        return false
    }

    private static func viewport(
        for targetFrame: DesktopRect,
        in displayFrame: DesktopRect
    ) -> DisplayViewport? {
        guard displayFrame.isFiniteAndPositive else { return nil }
        let normalizedMinX = (
            (targetFrame.x - displayFrame.x) / displayFrame.width
        ).clampedToUnitInterval
        let normalizedMinY = (
            (targetFrame.y - displayFrame.y) / displayFrame.height
        ).clampedToUnitInterval
        let normalizedMaxX = (
            (targetFrame.maxX - displayFrame.x) / displayFrame.width
        ).clampedToUnitInterval
        let normalizedMaxY = (
            (targetFrame.maxY - displayFrame.y) / displayFrame.height
        ).clampedToUnitInterval
        return DisplayViewport(
            x: normalizedMinX,
            y: normalizedMinY,
            width: normalizedMaxX - normalizedMinX,
            height: normalizedMaxY - normalizedMinY
        )
    }
}

public struct DisplayTarget: Equatable, Sendable {
    public let displayID: UInt32
    public let displayGeneration: UInt64
    public let desktopContextGeneration: UInt64

    public init(
        displayID: UInt32,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64
    ) {
        self.displayID = displayID
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
    }
}

public enum DisplayTargetResolution: Equatable, Sendable {
    case resolved(DisplayDescriptor)
    case staleDisplayGeneration
    case staleDesktopContextGeneration
    case displayUnavailable
}

public struct DesktopSpaceSnapshot: Equatable, Sendable {
    public let generation: UInt64
    public let desktopContextGeneration: UInt64
    public let displays: [DisplayDescriptor]
    public let selectedDisplayID: UInt32?
    public let fallbackDisplayID: UInt32?

    public init(
        generation: UInt64,
        desktopContextGeneration: UInt64,
        displays: [DisplayDescriptor],
        selectedDisplayID: UInt32? = nil,
        fallbackDisplayID: UInt32? = nil
    ) {
        self.generation = generation
        self.desktopContextGeneration = desktopContextGeneration
        self.displays = displays
        self.selectedDisplayID = selectedDisplayID
        self.fallbackDisplayID = fallbackDisplayID
    }

    public var logicalDisplays: [DisplayDescriptor] {
        let displayIDCounts = displays.reduce(into: [UInt32: Int]()) {
            counts, display in
            counts[display.id, default: 0] += 1
        }
        let spatiallyOrdered = displays.filter {
            $0.isValid && displayIDCounts[$0.id] == 1
        }.sorted {
            if $0.frame.x != $1.frame.x {
                return $0.frame.x < $1.frame.x
            }
            if $0.frame.y != $1.frame.y {
                return $0.frame.y < $1.frame.y
            }
            return $0.id < $1.id
        }
        var seenMirrorGroups = Set<UInt64>()
        return spatiallyOrdered.filter { display in
            guard let mirrorGroupID = display.mirrorGroupID else { return true }
            return seenMirrorGroups.insert(mirrorGroupID).inserted
        }
    }

    public var selectedDisplay: DisplayDescriptor? {
        guard let selectedDisplayID else { return nil }
        return logicalDisplay(for: selectedDisplayID)
    }

    public var fallbackDisplay: DisplayDescriptor? {
        guard let fallbackDisplayID else { return nil }
        return logicalDisplay(for: fallbackDisplayID)
    }

    public func selectedDisplay(at point: DesktopPoint?) -> DisplayDescriptor? {
        if
            let point,
            point.isFinite,
            let containingDisplay = logicalDisplays.first(where: {
                $0.frame.contains(point)
            })
        {
            return containingDisplay
        }
        return fallbackDisplay
    }

    public func selectingDisplay(at point: DesktopPoint?) -> DesktopSpaceSnapshot? {
        guard let selectedDisplay = selectedDisplay(at: point) else { return nil }
        return DesktopSpaceSnapshot(
            generation: generation,
            desktopContextGeneration: desktopContextGeneration,
            displays: displays,
            selectedDisplayID: selectedDisplay.id,
            fallbackDisplayID: fallbackDisplayID
        )
    }

    public func cycledDisplay(
        after displayID: UInt32,
        direction: DisplayCycleDirection
    ) -> DisplayDescriptor? {
        let logicalDisplays = logicalDisplays
        guard
            let currentDisplay = logicalDisplay(for: displayID),
            let currentIndex = logicalDisplays.firstIndex(where: {
                $0.id == currentDisplay.id
            }),
            !logicalDisplays.isEmpty
        else {
            return nil
        }
        let nextIndex: Int
        switch direction {
        case .next:
            nextIndex = (currentIndex + 1) % logicalDisplays.count
        case .previous:
            nextIndex = (currentIndex - 1 + logicalDisplays.count)
                % logicalDisplays.count
        }
        return logicalDisplays[nextIndex]
    }

    public func cyclingSelectedDisplay(
        _ direction: DisplayCycleDirection
    ) -> DesktopSpaceSnapshot? {
        guard
            let selectedDisplayID,
            let cycledDisplay = cycledDisplay(
                after: selectedDisplayID,
                direction: direction
            )
        else {
            return nil
        }
        return DesktopSpaceSnapshot(
            generation: generation,
            desktopContextGeneration: desktopContextGeneration,
            displays: displays,
            selectedDisplayID: cycledDisplay.id,
            fallbackDisplayID: fallbackDisplayID
        )
    }

    public func target(for displayID: UInt32) -> DisplayTarget? {
        guard let display = logicalDisplay(for: displayID) else { return nil }
        return DisplayTarget(
            displayID: display.id,
            displayGeneration: generation,
            desktopContextGeneration: desktopContextGeneration
        )
    }

    public var selectedTarget: DisplayTarget? {
        guard let selectedDisplay else { return nil }
        return target(for: selectedDisplay.id)
    }

    public func resolve(_ target: DisplayTarget) -> DisplayTargetResolution {
        guard target.displayGeneration == generation else {
            return .staleDisplayGeneration
        }
        guard target.desktopContextGeneration == desktopContextGeneration else {
            return .staleDesktopContextGeneration
        }
        guard let display = logicalDisplay(for: target.displayID) else {
            return .displayUnavailable
        }
        return .resolved(display)
    }

    public func display(containing point: DesktopPoint?) -> DisplayDescriptor? {
        let logicalDisplays = logicalDisplays
        if let point {
            guard point.isFinite else { return fallbackDisplay }
            return logicalDisplays.first(where: { $0.frame.contains(point) })
                ?? fallbackDisplay
        }
        return fallbackDisplay ?? logicalDisplays.first
    }

    private func logicalDisplay(for displayID: UInt32) -> DisplayDescriptor? {
        let matchingDescriptors = displays.filter { $0.id == displayID }
        guard
            matchingDescriptors.count == 1,
            let descriptor = matchingDescriptors.first,
            descriptor.isValid
        else {
            return nil
        }
        guard let mirrorGroupID = descriptor.mirrorGroupID else {
            return logicalDisplays.first(where: { $0.id == descriptor.id })
        }
        return logicalDisplays.first(where: { $0.mirrorGroupID == mirrorGroupID })
    }
}

extension Double {
    fileprivate var clampedToUnitInterval: Double {
        min(max(self, 0), 1)
    }
}

extension DesktopRect {
    fileprivate func interiorCoordinate(onX normalizedValue: Double) -> Double {
        min(x + normalizedValue * width, maxX.nextDown)
    }

    fileprivate func interiorCoordinate(onY normalizedValue: Double) -> Double {
        min(y + normalizedValue * height, maxY.nextDown)
    }
}
