import Foundation

/// What the overlay says during guided selection. Each state stays until the person presses a key or an answer comes.
/// None of them clicks by itself.
public enum OverlayGuidanceState: CaseIterable, Sendable {
    /// The person holds the last grid key down. Its release starts the search.
    case awaitingRelease
    case searching
    case proposed
    /// There is no control in the square or the small cell that the person chose. The search key looks around it.
    case nothingInCell
    /// The search key found nothing either.
    case noCandidate
    case outsideFrontWindow
    case incomplete
    case unavailable
    case changed
    case expired

    /// What has come of the search or of the click. Nil if that is not known yet, or if there is a control.
    var answer: String? {
        switch self {
        case .awaitingRelease, .searching, .proposed: nil
        case .nothingInCell: "No target here"
        case .noCandidate: "No nearby target"
        case .outsideFrontWindow: "Outside the front window"
        case .incomplete: "Couldn't check the whole window"
        case .unavailable: "Couldn't search this window"
        case .changed: "Target changed or covered"
        case .expired: "The app answered too slowly"
        }
    }
}

extension GuidedTargetQueryOutcome {
    /// What the overlay says if this answer has no control that the pointer may go to.
    func stateWithoutControl(for kind: GuidedTargetQueryKind) -> OverlayGuidanceState {
        switch self {
        case .found, .noCandidate: kind == .manual ? .noCandidate : .nothingInCell
        case .outsideFrontWindow: .outsideFrontWindow
        case .incomplete: .incomplete
        case .unavailable: .unavailable
        }
    }
}

/// What the overlay shows for guided selection.
public struct OverlayGuidanceAnnotation: Equatable, Sendable {
    public let state: OverlayGuidanceState
    public let proposedPoint: NormalizedGridPoint?
    public let proposedControl: NormalizedGridRect?
    /// The person has accepted the control, and its click follows.
    let isAccepted: Bool
    /// False if Arpino may not use the pointer. Then no key clicks.
    public let clicksAreOn: Bool
    /// Which control of the chosen cell this is, and how many there are. Only if there are several.
    let choiceNumber: Int?
    let choiceCount: Int?
    /// The key that clicks, as the text names it.
    let clickKeyName: String

    init(
        state: OverlayGuidanceState,
        proposedPoint: NormalizedGridPoint? = nil,
        proposedControl: NormalizedGridRect? = nil,
        isAccepted: Bool = false,
        clicksAreOn: Bool,
        choiceNumber: Int? = nil,
        choiceCount: Int? = nil,
        clickKeyName: String = "Space"
    ) {
        self.state = state
        self.clickKeyName = clickKeyName
        let hasProposal = state == .proposed
        self.proposedPoint = hasProposal ? proposedPoint : nil
        self.proposedControl = hasProposal ? proposedControl : nil
        self.isAccepted = hasProposal && isAccepted
        self.clicksAreOn = clicksAreOn
        self.choiceNumber = hasProposal ? choiceNumber : nil
        self.choiceCount = hasProposal ? choiceCount : nil
    }

    /// `action` says what the confirm key does, if the person has changed that. For an accepted control, it says what
    /// comes next.
    func statusFragments(action: [OverlayStatusFragment] = []) -> [OverlayStatusFragment] {
        func click(_ text: String = "to click", compact: String? = nil) -> [OverlayStatusFragment] {
            [clicksAreOn ? .instruction("\(clickKeyName) \(text)", compact: compact) : .clicksOff] + action
        }
        /// There is no control, but the click key still clicks where the letters lead.
        func answer(_ searchKeyText: String? = nil) -> [OverlayStatusFragment] {
            let search = searchKeyText.map {
                OverlayStatusFragment.instruction("\(KeyLegends.name(of: GridKeys.findControl)) \($0)")
            }
            return [state.answer.map { .answer($0) }, search].compactMap(\.self) + click("to click the exact spot")
        }
        let close = OverlayStatusFragment.close(onScreen: false)
        return switch state {
        case .awaitingRelease:
            [.waiting("Release to find nearby target")] + action + [close]
        case .searching:
            [.waiting("Finding nearby target…")] + action + [close]
        case .proposed where isAccepted:
            [.waiting("Target selected")] + action + [close]
        case .proposed:
            if let choiceNumber, let choiceCount, choiceCount > 1 {
                [.answer("Target \(choiceNumber) of \(choiceCount)", compact: "\(choiceNumber) of \(choiceCount)"),
                 .instruction("Tab or Shift-Tab to choose", compact: "Tab for next")] + click(compact: "") + [close]
            } else {
                [.answer("Target found")] + click() + [.undo, close]
            }
        case .nothingInCell: answer("to look around") + [close]
        case .noCandidate, .outsideFrontWindow: answer() + [.undo, close]
        case .incomplete: answer("to retry") + [close]
        case .unavailable: answer() + [close]
        case .changed, .expired: answer("to search again") + [close]
        }
    }
}
