import Foundation

/// What a search of guided selection looks for.
public enum GuidedTargetQueryKind: Equatable, Sendable {
    /// A control in the small cell that the last key of the grid chose. This search begins by itself, or with Tab.
    case automatic
    /// Controls in a wide area around the point. The person asks for it with a key, also while Guided is off.
    case manual
    /// All controls in the cell of the first two keys.
    case wholeCell
}

/// One search of guided selection. Each has another `attempt`, so a late answer never counts for a later search.
public struct GuidedTargetQuery: Equatable, Sendable {
    public let attempt: UInt64
    public let kind: GuidedTargetQueryKind
    /// The point that the person chose in the grid.
    public let anchor: DesktopPoint
    /// Where the click may go. An automatic search has the small cell of the last key here: a control that is only near
    /// this cell is not what the person aimed at.
    public let area: DesktopRect

    public init(attempt: UInt64, kind: GuidedTargetQueryKind, anchor: DesktopPoint, area: DesktopRect) {
        self.attempt = attempt
        self.kind = kind
        self.anchor = anchor
        self.area = area
    }

    /// The area of a manual search. To each side, it reaches as far as the corners of `chosen`, the part of the grid
    /// that the person has chosen so far, but at least 80 and at most 400 points. Nil if nothing of it lies in `frame`.
    static func wideArea(around anchor: DesktopPoint, chosen: DesktopRect, in frame: DesktopRect) -> DesktopRect? {
        let reach = min(max(hypot(chosen.width, chosen.height) / 2, 80), 400)
        return DesktopRect(x: anchor.x - reach, y: anchor.y - reach, width: 2 * reach, height: 2 * reach)
            .intersection(frame)
    }

    /// Whether the pointer may go to `target`: a whole point in the control and in the area.
    public func admits(target: DesktopPoint, controlFrame: DesktopRect) -> Bool {
        target.x == target.x.rounded() && target.y == target.y.rounded()
            && area.contains(target) && controlFrame.contains(target)
    }

    /// Whether these are answers to this search, and the pointer may go to each of them.
    func admits(_ controls: [GuidedTargetProposal]) -> Bool {
        !controls.isEmpty && controls.allSatisfy {
            $0.attempt == attempt && admits(target: $0.target, controlFrame: $0.controlFrame)
        }
    }
}

// MARK: - Answers

/// A place for the click that guided selection offers. It does not move while the person decides. Right before the
/// click, the app is asked again (`GuidedTargetProviding.checks`).
public struct GuidedTargetProposal: Equatable, Sendable {
    public let attempt: UInt64
    public let target: DesktopPoint
    public let controlFrame: DesktopRect
    public let token: TargetCandidateToken

    public init(attempt: UInt64, target: DesktopPoint, controlFrame: DesktopRect, token: TargetCandidateToken) {
        self.attempt = attempt
        self.target = target
        self.controlFrame = controlFrame
        self.token = token
    }
}

public enum GuidedTargetQueryOutcome: Equatable, Sendable {
    /// Every control that a click can reach. In a whole cell, they come from top to bottom and then from left to right,
    /// otherwise the nearest one first. If the search is not complete, there can be more of them.
    case found([GuidedTargetProposal], isComplete: Bool)
    case noCandidate
    case outsideFrontWindow
    /// Nothing was found, but the search did not see everything.
    case incomplete
    case unavailable
}

// MARK: - The provider

/// Finds controls for guided selection, and says whether one is still there when the pointer acts on it. The platform
/// provides it.
public protocol GuidedTargetProviding: AnyObject, Sendable {
    /// The answer can come on any thread, and at most once. The runtime calls this without its lock.
    func propose(_ query: GuidedTargetQuery, completion: @escaping @Sendable (GuidedTargetQueryOutcome) -> Void)
    /// The questions about a control that was found. They still work after the end of its search, because Free Mode can
    /// take the control along. The runtime calls this under its lock, so it returns at once.
    func checks(for proposal: GuidedTargetProposal) -> TargetChecks
    /// Ends the search. The runtime ignores its later answers. It calls this under its lock, so this must not wait, ask
    /// the app or call the runtime.
    func cancel(attempt: UInt64)
}
