public struct OverlayFrameAuthority: Equatable, Sendable {
    public let presentationGeneration: UInt64
    public let configurationGeneration: UInt64
    public let displayGeneration: UInt64
    public let desktopContextGeneration: UInt64
    public let geometryGeneration: UInt64
    public let scope: OverlayScope
    public let activeWindowIdentity: ActiveWindowGeometryIdentity?
    public let capabilityGeneration: UInt64
    public let themeGeneration: UInt64

    init(frame: OverlayFrame) {
        presentationGeneration = frame.presentationGeneration
        configurationGeneration = frame.configurationGeneration
        displayGeneration = frame.displayGeneration
        desktopContextGeneration = frame.desktopContextGeneration
        geometryGeneration = frame.geometryGeneration
        scope = frame.scope
        activeWindowIdentity = frame.activeWindowIdentity
        capabilityGeneration = frame.capabilityGeneration
        themeGeneration = frame.theme.generation
    }
}

public struct CoordinatedOverlayPresentationUnit: Equatable, Sendable {
    public let displayTarget: DisplayTarget
    public let targetFrame: DesktopRect
    public let displayViewport: DisplayViewport
    public let windowViewport: DisplayViewport
    public let displayGeometryStamp: DisplayGeometryStamp
    public let frame: OverlayFrame

    init?(
        region: CoordinatedOverlayRegion,
        frame: OverlayFrame
    ) {
        guard
            frame.scope == .activeWindow,
            frame.activeWindowIdentity != nil,
            frame.pointerEffectsAvailable == false,
            frame.displayID == region.displayTarget.displayID,
            frame.displayGeneration
                == region.displayTarget.displayGeneration,
            frame.desktopContextGeneration
                == region.displayTarget.desktopContextGeneration,
            frame.displayViewport == region.displayViewport,
            frame.windowViewport == region.windowViewport,
            frame.displayGeometryStamp == region.displayGeometryStamp
        else {
            return nil
        }
        displayTarget = region.displayTarget
        targetFrame = region.targetFrame
        displayViewport = region.displayViewport
        windowViewport = region.windowViewport
        displayGeometryStamp = region.displayGeometryStamp
        self.frame = frame
    }
}

public struct CoordinatedOverlayPresentation: Equatable, Sendable {
    public let authority: OverlayFrameAuthority
    public let units: [CoordinatedOverlayPresentationUnit]

    init?(units: [CoordinatedOverlayPresentationUnit]) {
        guard
            units.count > 1,
            let first = units.first
        else {
            return nil
        }
        let authority = first.frame.frameAuthority
        guard
            authority.scope == .activeWindow,
            authority.activeWindowIdentity != nil,
            units.allSatisfy({ unit in
                unit.frame.frameAuthority == authority
                    && unit.frame.pointerEffectsAvailable == false
            }),
            Set(units.map(\.displayTarget.displayID)).count == units.count
        else {
            return nil
        }
        self.authority = authority
        self.units = units
    }

    public func stalenessReason(
        against authority: OverlayPresentationAuthority
    ) -> OverlayFrameStalenessReason? {
        units[0].frame.stalenessReason(against: authority)
    }
}

public extension OverlayFrame {
    var frameAuthority: OverlayFrameAuthority {
        OverlayFrameAuthority(frame: self)
    }
}

public extension OverlayPresentationAuthority {
    func accepting(
        _ presentation: CoordinatedOverlayPresentation
    ) -> OverlayPresentationAuthority? {
        guard presentation.stalenessReason(against: self) == nil else {
            return nil
        }
        return accepting(presentation.units[0].frame)
    }
}

public protocol CoordinatedOverlayPresenting: OverlayPresenting {
    func present(
        _ presentation: CoordinatedOverlayPresentation,
        completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void
    )
}
