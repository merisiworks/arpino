import Foundation

/// Fixed, truthful states for a guided selection. Each one is shown until the
/// user acts; none of them clicks by itself.
public enum OverlayGuidanceState: Equatable, Sendable {
    /// The final grid key is still held; releasing it starts the search.
    case awaitingRelease
    case searching
    case proposed
    /// A local visual suggestion: a nearby spot, not a verified button.
    case suggested
    case noCandidate
    case outsideActiveWindow
    case noSupportedButtons
    case buttonTooFar
    case ambiguous
    case incomplete
    case unavailable
    case changed
    case expired
}

/// Advisory drawing and status data for guided selection. The proposed point
/// and control are fixed when the proposal is accepted.
public struct OverlayGuidanceAnnotation: Equatable, Sendable {
    public let state: OverlayGuidanceState
    public let proposedPoint: NormalizedGridPoint?
    public let proposedControl: NormalizedGridRect?
    /// False when pointer output is not enabled; Space then does nothing.
    public let clickingAvailable: Bool
    /// Present only for an ordered native Smart cell catalog.
    public let choiceNumber: Int?
    public let choiceCount: Int?
    /// The key the status text names for clicking; Space for every
    /// configuration without in-overlay action bindings.
    public let clickKeyName: String

    public init(
        state: OverlayGuidanceState,
        proposedPoint: NormalizedGridPoint? = nil,
        proposedControl: NormalizedGridRect? = nil,
        clickingAvailable: Bool,
        choiceNumber: Int? = nil,
        choiceCount: Int? = nil,
        clickKeyName: String = "Space"
    ) {
        self.state = state
        self.clickKeyName = clickKeyName
        let hasProposal = state == .proposed || state == .suggested
        self.proposedPoint = hasProposal ? proposedPoint : nil
        self.proposedControl = hasProposal ? proposedControl : nil
        self.clickingAvailable = clickingAvailable
        self.choiceNumber = hasProposal ? choiceNumber : nil
        self.choiceCount = hasProposal ? choiceCount : nil
    }

    /// Whether a fresh Space press can act in this state.
    public var acceptsConfirmation: Bool {
        clickingAvailable && state != .searching && state != .awaitingRelease
    }

    public var statusText: String { statusFragments.statusText() }

    public var statusFragments: [OverlayStatusFragment] {
        let exactGrid: OverlayStatusFragment = clickingAvailable
            ? .instruction("\(clickKeyName) clicks exact grid spot")
            : .state("Clicks off · Esc, then turn on in the menu", compact: "Clicks off")
        let undo = OverlayStatusFragment.instruction("Delete to undo", compact: "")
        let cancel = OverlayStatusFragment.instruction("Escape to cancel", compact: "")
        return switch state {
        case .awaitingRelease:
            // The grid key is still held; its release starts the search.
            [.state("Release to find nearby target"), cancel]
        case .searching:
            [.state("Finding nearby target…"), cancel]
        case .proposed:
            if let choiceNumber, let choiceCount, choiceCount > 1 {
                clickingAvailable
                    ? [.state("Target \(choiceNumber) of \(choiceCount)", compact: "\(choiceNumber) of \(choiceCount)"), .instruction("Tab / Shift-Tab to choose", compact: "[Tab] Next"), .instruction("\(clickKeyName) to click", compact: ""), cancel]
                    : [.state("Target \(choiceNumber) of \(choiceCount)", compact: "\(choiceNumber) of \(choiceCount)"), .instruction("Tab / Shift-Tab to choose", compact: "[Tab] Next"), .state("Clicks off · Esc, then turn on in the menu", compact: "Clicks off"), cancel]
            } else {
            clickingAvailable
                ? [.state("Target found"), .instruction("\(clickKeyName) to click", compact: "[\(clickKeyName)] Click"), undo, cancel]
                : [.state("Target found"), .state("Clicks off · Esc, then turn on in the menu", compact: "Clicks off"), cancel]
            }
        case .suggested:
            clickingAvailable
                ? [.state("Suggested spot"), .instruction("\(clickKeyName) to click it", compact: "[\(clickKeyName)] Click"), undo, cancel]
                : [.state("Suggested spot"), .state("Clicks off · Esc, then turn on in the menu", compact: "Clicks off"), cancel]
        case .noCandidate:
            [.state("No nearby target"), exactGrid, undo, cancel]
        case .outsideActiveWindow:
            [.state("Outside the active window"), exactGrid, undo, cancel]
        case .noSupportedButtons:
            [.state("No supported targets found in this window"), exactGrid, undo, cancel]
        case .buttonTooFar:
            [.state("Target too far from the selected spot"), exactGrid, undo, cancel]
        case .ambiguous:
            [.state("Targets equally close"), .instruction("\(KeyLegends.glyph(forKey: "C")) to retry"), exactGrid, cancel]
        case .incomplete:
            [.state("Couldn't check whole window"), .instruction("\(KeyLegends.glyph(forKey: "C")) to retry"), exactGrid, cancel]
        case .unavailable:
            [.state("Target guidance unavailable"), exactGrid, cancel]
        case .changed:
            [.state("Target changed or covered"), .instruction("\(KeyLegends.glyph(forKey: "C")) to search again"), exactGrid, cancel]
        case .expired:
            [.state("App answered too slowly"), .instruction("\(KeyLegends.glyph(forKey: "C")) to search again"), exactGrid, cancel]
        }
    }
}
