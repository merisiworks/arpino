import Foundation

/// Whether a completed grid selection proposes a nearby button before
/// clicking. `guided` also checks the chosen main cell: one verified control
/// there moves the pointer to it, several can be cycled. (This was the
/// separate "Smart Guided" choice until the owner merged the two,
/// 2026-11-10.) `exactGrid` keeps the original release-to-click behavior.
public enum SelectionGuidanceMode: String, Equatable, Sendable, CaseIterable {
    case guided
    case exactGrid

    /// The stored name of the former Smart Guided choice, read as `guided`.
    static let mergedSmartGuidedRawValue = "smartGuided"

    public static let `default` = SelectionGuidanceMode.guided
}

public enum GuidedTargetQueryKind: Equatable, Sendable {
    /// Started by a completed grid selection while guidance is on.
    case automatic
    /// Started by the explicit assist key; allowed even when guidance is off.
    case manual
    /// Complete selected-cell uniqueness, never nearest-target ranking.
    case singleTargetCell
}

/// One immutable nearby-button request. `attempt` is unique for the runtime's
/// lifetime, so a late answer can never match a newer request.
public struct GuidedTargetQuery: Equatable, Sendable {
    /// Edge distance from the grid point to a control, in logical points.
    public static let automaticEdgeDistance: Double = 80
    /// Separate bound on how far a proposal may move the click point.
    public static let automaticTravel: Double = 80
    public static let maximumManualDistance: Double = 400

    public let attempt: UInt64
    public let kind: GuidedTargetQueryKind
    public let anchor: DesktopPoint
    /// The current display. A proposal must stay inside it.
    public let displayFrame: DesktopRect
    public let maximumEdgeDistance: Double
    public let maximumTravel: Double
    public let selectedCell: DesktopRect?

    public init(
        attempt: UInt64,
        kind: GuidedTargetQueryKind,
        anchor: DesktopPoint,
        displayFrame: DesktopRect,
        maximumEdgeDistance: Double = GuidedTargetQuery.automaticEdgeDistance,
        maximumTravel: Double = GuidedTargetQuery.automaticTravel,
        selectedCell: DesktopRect? = nil
    ) {
        self.attempt = attempt
        self.kind = kind
        self.anchor = anchor
        self.displayFrame = displayFrame
        self.maximumEdgeDistance = maximumEdgeDistance
        self.maximumTravel = maximumTravel
        self.selectedCell = selectedCell
    }

    /// Accepts a proposed point only if it is a whole point inside the
    /// display and the visible control, and within the travel bound.
    public func admits(target: DesktopPoint, controlFrame: DesktopRect) -> Bool {
        guard
            (kind != .singleTargetCell || selectedCell?.contains(target) == true),
            target.isFinite,
            target.x == target.x.rounded(),
            target.y == target.y.rounded(),
            displayFrame.contains(target),
            controlFrame.contains(target),
            maximumTravel.isFinite,
            maximumTravel >= 0
        else {
            return false
        }
        let dx = target.x - anchor.x
        let dy = target.y - anchor.y
        return (dx * dx + dy * dy).squareRoot() <= maximumTravel
    }

    /// Identifies only a valid selected point rejected for excessive travel.
    /// Invalid geometry remains a generic failure at the provider boundary.
    public func exceedsTravel(target: DesktopPoint, controlFrame: DesktopRect) -> Bool {
        guard
            anchor.isFinite,
            target.isFinite,
            target.x == target.x.rounded(),
            target.y == target.y.rounded(),
            displayFrame.contains(target),
            controlFrame.contains(target),
            maximumTravel.isFinite,
            maximumTravel >= 0
        else {
            return false
        }
        let dx = target.x - anchor.x
        let dy = target.y - anchor.y
        let distance = (dx * dx + dy * dy).squareRoot()
        return distance.isFinite && distance > maximumTravel
    }
}

/// Opaque identity of one local visual suggestion. It names a box chosen
/// from one detector run for one attempt; it is never an Accessibility
/// token and proves no enabled state, action, meaning or uniqueness.
public struct VisualSuggestionIdentity: Hashable, Sendable {
    public let attempt: UInt64
    /// Deterministic position in that run's admitted, ordered candidates.
    public let ordinal: UInt32

    public init(attempt: UInt64, ordinal: UInt32) {
        self.attempt = attempt
        self.ordinal = ordinal
    }
}

/// Where a proposal came from. Only `.native` carries scanner identity;
/// `.advisory` is a suggested coordinate that needs its own fresh
/// image-and-context confirmation and can never enter Smart's move path.
public enum GuidedTargetIdentity: Equatable, Sendable {
    case native(TargetCandidateToken)
    case advisory(VisualSuggestionIdentity)
}

/// A fixed proposal. It is advisory data and never pointer authority.
public struct GuidedTargetProposal: Equatable, Sendable {
    public let attempt: UInt64
    public let target: DesktopPoint
    public let controlFrame: DesktopRect
    public let identity: GuidedTargetIdentity

    public init(
        attempt: UInt64,
        target: DesktopPoint,
        controlFrame: DesktopRect,
        token: TargetCandidateToken
    ) {
        self.attempt = attempt
        self.target = target
        self.controlFrame = controlFrame
        identity = .native(token)
    }

    /// A local visual suggestion. Its frame is the detector box, not a
    /// verified control frame.
    public init(
        attempt: UInt64,
        target: DesktopPoint,
        controlFrame: DesktopRect,
        suggestion: VisualSuggestionIdentity
    ) {
        self.attempt = attempt
        self.target = target
        self.controlFrame = controlFrame
        identity = .advisory(suggestion)
    }

    /// Scanner-scoped opaque identity; nil for visual suggestions.
    public var nativeToken: TargetCandidateToken? {
        if case .native(let token) = identity { return token }
        return nil
    }

    public var isAdvisory: Bool { nativeToken == nil }
}

public enum GuidedTargetQueryOutcome: Equatable, Sendable {
    case proposed(GuidedTargetProposal)
    /// A complete, spatially ordered native set in one selected Smart cell.
    /// These are preview choices; none grants automatic pointer movement.
    case multiple([GuidedTargetProposal])
    /// No eligible control in range, or the nearest one would move the click
    /// further than the travel bound.
    case noCandidate
    case outsideActiveWindow
    case noSupportedButtons
    case buttonTooFar
    /// Equally near controls; nothing is preselected.
    case ambiguous
    /// The scan could not cover everything that might change the answer.
    case incomplete
    case unavailable
}

/// Proof-free result of a fresh confirmation check. `submissionCheck` repeats
/// the window-ownership check at the pointer submission gate; it must stay
/// cheap and must not prompt or read window contents.
public struct GuidedConfirmedTarget: Sendable {
    public let target: DesktopPoint
    /// Optional live reads before the cheap submission check. On Linux the
    /// active client and its AT-SPI control are verified again after a move.
    /// Like Quick Mode, a failed probe must revoke the cheap proof too.
    public let submissionProbe: (@Sendable () -> Bool)?
    public let submissionCheck: @Sendable () -> Bool

    public init(
        target: DesktopPoint,
        submissionProbe: (@Sendable () -> Bool)? = nil,
        submissionCheck: @escaping @Sendable () -> Bool
    ) {
        self.target = target
        self.submissionProbe = submissionProbe
        self.submissionCheck = submissionCheck
    }
}

public enum GuidedTargetConfirmationOutcome: Sendable {
    case confirmed(GuidedConfirmedTarget)
    /// The control moved, changed, disappeared or is covered.
    case changed
    /// The app answered too slowly for the read to count as current. Nothing
    /// is known to be wrong with the control, so searching again can succeed.
    case expired
    /// Its window or context could not be established.
    case unavailable
}

/// Finds and revalidates a nearby control. The runtime calls it only outside
/// its own lock; completions may arrive on any thread, at most once each.
public protocol GuidedTargetProviding: AnyObject, Sendable {
    func propose(
        _ query: GuidedTargetQuery,
        completion: @escaping @Sendable (GuidedTargetQueryOutcome) -> Void
    )
    func confirm(
        _ proposal: GuidedTargetProposal,
        completion: @escaping @Sendable (GuidedTargetConfirmationOutcome) -> Void
    )
    /// Stops work for `attempt` if it is still current. Later completions for
    /// it are ignored by the runtime regardless.
    func cancel(attempt: UInt64)
    /// Lock-only retirement before runtime queues provider cleanup. Must not
    /// perform native reads, await, or call a client callback.
    func retireSynchronously(attempt: UInt64)
}

public extension GuidedTargetProviding {
    func retireSynchronously(attempt: UInt64) {}
}

/// Versioned, typed storage format for the guidance preference. Unknown or
/// damaged data decodes to nil so callers keep their last known good value.
public enum SelectionGuidancePreferenceCodec {
    public static let currentVersion = 1

    private struct Stored: Codable {
        let version: Int
        let mode: String
    }

    public static func encode(_ mode: SelectionGuidanceMode) -> Data? {
        try? JSONEncoder().encode(
            Stored(version: currentVersion, mode: mode.rawValue)
        )
    }

    public static func decode(_ data: Data) -> SelectionGuidanceMode? {
        guard
            let stored = try? JSONDecoder().decode(Stored.self, from: data),
            stored.version == currentVersion
        else {
            return nil
        }
        if stored.mode == SelectionGuidanceMode.mergedSmartGuidedRawValue { return .guided }
        return SelectionGuidanceMode(rawValue: stored.mode)
    }
}
