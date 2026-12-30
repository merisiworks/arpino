import ArpinoCore
import Foundation

/// Guided selection: finds the controls near the point or in the grid cell that the person chose, and looks once more
/// at the one that the pointer acts on.
///
/// The provider only answers. The runtime decides about the click and sends it.
public final class MacGuidedTargetProvider: GuidedTargetProviding {
    private let searcher: ControlSearcher

    /// - Parameter asksChromiumApps: Whether the person lets Arpino ask an app to describe its pages.
    public convenience init(pageMotion: PageMotion, asksChromiumApps: @escaping @MainActor () -> Bool) {
        self.init(searcher: ControlSearcher(pageMotion: pageMotion, asksChromiumApps: asksChromiumApps))
    }

    init(searcher: ControlSearcher) { self.searcher = searcher }

    public func propose(
        _ query: GuidedTargetQuery, completion: @escaping @Sendable (GuidedTargetQueryOutcome) -> Void
    ) {
        guard searcher.begin(query.attempt) else { return completion(.unavailable) }
        Task { @MainActor in completion(await find(query)) }
    }

    public func checks(for proposal: GuidedTargetProposal) -> TargetChecks { searcher.checks(for: proposal.token) }

    public func cancel(attempt: UInt64) { searcher.end(attempt) }

    @MainActor
    private func find(_ query: GuidedTargetQuery) async -> GuidedTargetQueryOutcome {
        do throws(SearchFailure) {
            let found = try await searcher.search(query.attempt, for: .suggestions(query))
            guard !found.controls.isEmpty else { return found.isComplete ? .noCandidate : .incomplete }
            return .found(found.controls.map {
                GuidedTargetProposal(attempt: query.attempt, target: $0.point, controlFrame: $0.frame, token: $0.token)
            }, isComplete: found.isComplete)
        } catch {
            return error == .outsideWindow ? .outsideFrontWindow : .unavailable
        }
    }
}
