import Testing
@testable import ArpinoCore

/// The searches of Guided for a control near the chosen spot, and its looks before the pointer goes there. Each one
/// waits for the test.
final class ManualGuidedSearches: GuidedTargetProviding, Sendable {
    struct Search: Sendable {
        let query: GuidedTargetQuery
        let end: @Sendable (GuidedTargetQueryOutcome) -> Void

        /// Ends the search with this button.
        @discardableResult
        func find(_ frame: DesktopRect, at point: DesktopPoint, isComplete: Bool = true) -> GuidedTargetProposal {
            let proposal = GuidedTargetProposal(
                attempt: query.attempt, target: point, controlFrame: frame,
                token: TargetCandidateToken(requestGeneration: query.attempt, ordinal: 0))
            end(.found([proposal], isComplete: isComplete))
            return proposal
        }

        /// Ends the search with three buttons, from left to right. By default, they are too far apart for a small cell.
        @discardableResult
        func findThree(from first: Double = 1_360, apart distance: Double = 28) -> [GuidedTargetProposal] {
            let controls = (0..<3).map { index in
                let x = first + distance * Double(index)
                return GuidedTargetProposal(
                    attempt: query.attempt, target: DesktopPoint(x: x, y: 24),
                    controlFrame: DesktopRect(x: x - 10, y: 14, width: 20, height: 20),
                    token: TargetCandidateToken(requestGeneration: query.attempt, ordinal: UInt32(index)))
            }
            end(.found(controls, isComplete: true))
            return controls
        }
    }

    private struct State {
        var searches: [Search] = []
        var cellSearches: [Search] = []
        var ended: [UInt64] = []
        var cellsWait = false
    }

    let looks: ManualLooks<GuidedTargetProposal>
    private let state = Locked(State())

    init(at desk: AnswerDesk) { looks = ManualLooks(at: desk) }

    /// The searches around a spot, in order.
    var searches: [Search] { state.value.searches }
    /// The searches in a whole cell of the first grid, in order. They find nothing at once, unless the test calls
    /// `holdCellSearches()`.
    var cellSearches: [Search] { state.value.cellSearches }
    /// The looks at a control before the pointer goes there, in order.
    var checks: [ManualLooks<GuidedTargetProposal>.Check] { looks.checks }
    /// The attempts that the runtime has ended.
    var endedAttempts: [UInt64] { state.value.ended }

    /// From now on, a search in a cell waits for the test, too.
    func holdCellSearches() { state.update { $0.cellsWait = true } }

    func propose(_ query: GuidedTargetQuery, completion: @escaping @Sendable (GuidedTargetQueryOutcome) -> Void) {
        let search = Search(query: query, end: completion)
        let endsNow = state.update { state in
            guard query.kind == .wholeCell else {
                state.searches.append(search)
                return false
            }
            state.cellSearches.append(search)
            return !state.cellsWait
        }
        if endsNow { completion(.noCandidate) }
    }

    func checks(for proposal: GuidedTargetProposal) -> TargetChecks { looks.checks(for: proposal) }
    func cancel(attempt: UInt64) { state.update { $0.ended.append(attempt) } }
}
