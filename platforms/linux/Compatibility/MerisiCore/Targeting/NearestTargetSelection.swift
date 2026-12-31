/// Platform-free nearest-control selection for target attraction.
///
/// Candidates carry only an opaque request-scoped token, a control role class
/// and a desktop frame. No labels, titles, values or other user content cross
/// this boundary. Selection never implies an action: it only proposes an
/// action point that a caller must revalidate before any pointer effect.

public enum TargetControlRole: String, Equatable, Hashable, Sendable {
    case button
    case checkBox
    case radioButton
    case link
    case popUpButton
    case menuButton
    case menuItem
    case disclosureTriangle
    /// Text-input family; native sessions retain the exact field/area role.
    case textField
    /// Row, cell or image item admitted only with a structural selection or
    /// AXPress proof; native sessions retain the exact role and proof kind.
    case selectableItem

    /// Only AX roles that can represent a container of further actionable
    /// controls are traversed after their own candidate check. Ordinary
    /// buttons remain leaves so scanning does not begin reading their
    /// content-oriented descendants. AXLink keeps the generic traversal
    /// behavior it had before it was classified as a supported control.
    public var mayContainActionableDescendants: Bool {
        switch self {
        case .link, .popUpButton, .menuButton, .menuItem, .disclosureTriangle, .textField,
             .selectableItem:
            true
        case .button, .checkBox, .radioButton:
            false
        }
    }
}

/// Opaque identity of one candidate within one scan request. It is only
/// meaningful to the scanner session that issued it and becomes stale as soon
/// as that session ends or another request starts.
public struct TargetCandidateToken: Hashable, Sendable {
    public let requestGeneration: UInt64
    public let ordinal: UInt32

    public init(requestGeneration: UInt64, ordinal: UInt32) {
        self.requestGeneration = requestGeneration
        self.ordinal = ordinal
    }
}

public struct TargetCandidate: Equatable, Sendable {
    public let token: TargetCandidateToken
    public let role: TargetControlRole
    public let frame: DesktopRect

    public init(
        token: TargetCandidateToken,
        role: TargetControlRole,
        frame: DesktopRect
    ) {
        self.token = token
        self.role = role
        self.frame = frame
    }
}

public enum NearestTargetQueryFailure: Equatable, Sendable {
    case anchorNotFinite
    case allowedBoundsInvalid
    case anchorOutsideAllowedBounds
    case searchDistanceInvalid
    case tieToleranceInvalid
    case duplicateCandidateToken
}

/// Caller-supplied search parameters. `allowedBounds` is the desktop region
/// the pointer may be attracted into (for example the grid's display or
/// overlay frame); it is deliberately not derived from any overlay margin.
public struct NearestTargetQuery: Equatable, Sendable {
    /// Upper bound that keeps any caller from turning attraction into a
    /// remote jump across the desktop.
    public static let maximumSupportedSearchDistance: Double = 400
    public static let maximumSupportedTieTolerance: Double = 8

    public let anchor: DesktopPoint
    public let allowedBounds: DesktopRect
    /// Inclusive Euclidean distance, in logical points, from the anchor to
    /// the nearest edge of a candidate's visible frame.
    public let maximumDistance: Double
    /// Edge and center distance differences at or below this value are ties.
    public let tieTolerance: Double

    public init(
        anchor: DesktopPoint,
        allowedBounds: DesktopRect,
        maximumDistance: Double,
        tieTolerance: Double = 0.5
    ) {
        self.anchor = anchor
        self.allowedBounds = allowedBounds
        self.maximumDistance = maximumDistance
        self.tieTolerance = tieTolerance
    }

    public var validationFailure: NearestTargetQueryFailure? {
        guard anchor.isFinite else { return .anchorNotFinite }
        guard allowedBounds.isFiniteAndPositive else {
            return .allowedBoundsInvalid
        }
        guard allowedBounds.contains(anchor) else {
            return .anchorOutsideAllowedBounds
        }
        guard
            maximumDistance.isFinite,
            maximumDistance >= 0,
            maximumDistance <= Self.maximumSupportedSearchDistance
        else {
            return .searchDistanceInvalid
        }
        guard
            tieTolerance.isFinite,
            tieTolerance >= 0,
            tieTolerance <= Self.maximumSupportedTieTolerance
        else {
            return .tieToleranceInvalid
        }
        return nil
    }
}

public struct TargetMatch: Equatable, Sendable {
    public let candidate: TargetCandidate
    /// Candidate frame clipped to the allowed bounds and any extra clip.
    public let visibleFrame: DesktopRect
    /// Whole desktop point inside `visibleFrame` and the allowed bounds.
    public let actionPoint: DesktopPoint
    public let edgeDistance: Double
    public let centerDistance: Double
}

/// Geometry policy only; callers still prove native identity and visibility.
public enum TargetActionPointPolicy: Equatable, Sendable {
    case controlCenter
    case textFieldNearAnchor(DesktopPoint)
    case selectableItemNearAnchor(DesktopPoint)

    public var isValid: Bool {
        switch self {
        case .controlCenter: true
        case let .textFieldNearAnchor(anchor), let .selectableItemNearAnchor(anchor): anchor.isFinite
        }
    }
}

public enum TargetActionPoint {
    public static func resolve(
        role: TargetControlRole, visibleFrame: DesktopRect,
        policy: TargetActionPointPolicy
    ) -> DesktopPoint? {
        guard visibleFrame.isFiniteAndPositive, policy.isValid else { return nil }
        let anchor: DesktopPoint?
        switch (role, policy) {
        case let (.textField, .textFieldNearAnchor(value)),
             let (.selectableItem, .selectableItemNearAnchor(value)):
            anchor = value
        default:
            anchor = nil
        }
        if let anchor {
            func axis(_ value: Double, minimum: Double, maximum: Double) -> Double? {
                let lower = (minimum + 1).rounded(.up)
                let upper = (maximum - 1).rounded(.down)
                guard lower.isFinite, upper.isFinite, lower <= upper else { return nil }
                let point = min(max(value.rounded(.toNearestOrAwayFromZero), lower), upper)
                guard point - minimum >= 1, maximum - point >= 1 else { return nil }
                return point
            }
            guard let x = axis(anchor.x, minimum: visibleFrame.x, maximum: visibleFrame.maxX),
                  let y = axis(anchor.y, minimum: visibleFrame.y, maximum: visibleFrame.maxY)
            else { return nil }
            let point = DesktopPoint(x: x, y: y)
            return visibleFrame.contains(point) ? point : nil
        }
        return WholePointPointerTarget.resolve(
            DesktopPoint(x: visibleFrame.x + visibleFrame.width / 2,
                         y: visibleFrame.y + visibleFrame.height / 2),
            in: visibleFrame)
    }
}

public enum NearestTargetSelection: Equatable, Sendable {
    case selected(TargetMatch)
    /// Two or more candidates tie within the query tolerance. Ordered by
    /// token ordinal; none is preselected.
    case ambiguous([TargetMatch])
    case noCandidateInRange
    case invalidQuery(NearestTargetQueryFailure)
}

public enum NearestTargetSelector {
    /// Ranking: smallest edge distance, then smallest center distance, then
    /// token ordinal. Candidates with invalid, fully clipped or out-of-range
    /// frames are dropped. Returns an empty list for an invalid query.
    public static func rankedMatches(
        _ candidates: some Sequence<TargetCandidate>,
        query: NearestTargetQuery,
        clippingTo extraClip: DesktopRect? = nil
    ) -> [TargetMatch] {
        guard query.validationFailure == nil else { return [] }
        return candidates
            .compactMap { match($0, query: query, extraClip: extraClip) }
            .sorted(by: ranksBefore)
    }

    /// The ranking order used by `rankedMatches`: edge distance, then center
    /// distance, then token ordinal.
    public static func ranksBefore(_ lhs: TargetMatch, _ rhs: TargetMatch) -> Bool {
        if lhs.edgeDistance != rhs.edgeDistance {
            return lhs.edgeDistance < rhs.edgeDistance
        }
        if lhs.centerDistance != rhs.centerDistance {
            return lhs.centerDistance < rhs.centerDistance
        }
        return lhs.candidate.token.ordinal < rhs.candidate.token.ordinal
    }

    /// Whether two matches are indistinguishable within the query's tie
    /// tolerance on both edge and center distance.
    public static func ties(
        _ lhs: TargetMatch,
        _ rhs: TargetMatch,
        query: NearestTargetQuery
    ) -> Bool {
        abs(lhs.edgeDistance - rhs.edgeDistance) <= query.tieTolerance
            && abs(lhs.centerDistance - rhs.centerDistance)
                <= query.tieTolerance
    }

    public static func select(
        _ candidates: some Sequence<TargetCandidate>,
        query: NearestTargetQuery,
        clippingTo extraClip: DesktopRect? = nil
    ) -> NearestTargetSelection {
        if let failure = query.validationFailure {
            return .invalidQuery(failure)
        }
        let candidates = Array(candidates)
        guard Set(candidates.map(\.token)).count == candidates.count else {
            return .invalidQuery(.duplicateCandidateToken)
        }
        let ranked = rankedMatches(
            candidates,
            query: query,
            clippingTo: extraClip
        )
        guard let best = ranked.first else { return .noCandidateInRange }
        let tied = ranked.filter { ties($0, best, query: query) }
        guard tied.count > 1 else { return .selected(best) }
        return .ambiguous(
            tied.sorted { $0.candidate.token.ordinal < $1.candidate.token.ordinal }
        )
    }

    private static func match(
        _ candidate: TargetCandidate,
        query: NearestTargetQuery,
        extraClip: DesktopRect?
    ) -> TargetMatch? {
        guard
            candidate.frame.isFiniteAndPositive,
            var visible = candidate.frame.intersection(query.allowedBounds)
        else {
            return nil
        }
        if let extraClip {
            guard let clipped = visible.intersection(extraClip) else {
                return nil
            }
            visible = clipped
        }
        let center = DesktopPoint(
            x: visible.x + visible.width / 2,
            y: visible.y + visible.height / 2
        )
        guard
            let actionPoint = TargetActionPoint.resolve(
                role: candidate.role, visibleFrame: visible,
                policy: candidate.role == .selectableItem
                    ? .selectableItemNearAnchor(query.anchor)
                    : .textFieldNearAnchor(query.anchor)
            ),
            query.allowedBounds.contains(actionPoint)
        else {
            return nil
        }
        let edgeDistance = distance(from: query.anchor, to: visible)
        guard
            edgeDistance.isFinite,
            edgeDistance <= query.maximumDistance
        else {
            return nil
        }
        let centerDistance = length(
            center.x - query.anchor.x,
            center.y - query.anchor.y
        )
        guard centerDistance.isFinite else { return nil }
        return TargetMatch(
            candidate: candidate,
            visibleFrame: visible,
            actionPoint: actionPoint,
            edgeDistance: edgeDistance,
            centerDistance: centerDistance
        )
    }

    private static func distance(
        from point: DesktopPoint,
        to rect: DesktopRect
    ) -> Double {
        let dx = max(rect.x - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.y - point.y, 0, point.y - rect.maxY)
        return length(dx, dy)
    }

    private static func length(_ dx: Double, _ dy: Double) -> Double {
        (dx * dx + dy * dy).squareRoot()
    }

}
