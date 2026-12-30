import Foundation
import Testing
@testable import ArpinoCore

/// The searches of Quick Mode for the controls of a window, and its looks before a click. Each one waits for the test.
final class ManualControlSearches: RuntimeQuickModeProviding, Sendable {
    struct Search: Sendable {
        let session: UInt64
        /// The display of the window.
        let scope: DesktopRect
        /// The part of it that the person has chosen, if any.
        let area: DesktopRect?
        let end: @Sendable (RuntimeQuickModeDiscovery) -> Void

        /// Ends the search with these controls.
        @discardableResult
        func find(_ controls: Controls = .oneButton) throws -> QuickModeCatalogRequest {
            let labels = try controls.request(for: self)
            end(.complete(labels))
            return labels
        }
    }

    /// The controls of a window, in rows of eight. Each has 70 by 36 points.
    struct Controls: Sendable {
        var count = 1
        var roles: [TargetControlRole] = []
        var names: [String] = []
        /// Where they are. All others lie in rows of eight.
        var frames: [DesktopRect] = []
        var hasAllNames = true
        /// Whether the search has seen the whole window.
        var isComplete = true
        var window = ManualWindow.frame

        static let oneButton = Controls()

        func request(for search: Search) throws -> QuickModeCatalogRequest {
            let window = try #require(search.scope.intersection(window))
            let part = search.area ?? window
            let candidates = (0..<count).map { index in
                TargetCandidate(
                    token: TargetCandidateToken(requestGeneration: 1, ordinal: UInt32(index)),
                    role: roles.indices.contains(index) ? roles[index] : .button,
                    frame: frames.indices.contains(index) ? frames[index] : DesktopRect(
                        x: part.x + 50 + Double(index % 8) * 90, y: part.y + 80 + Double(index / 8) * 60,
                        width: 70, height: 36))
            }
            return QuickModeCatalogRequest(
                sessionGeneration: search.session, requestGeneration: 1, scope: window, candidates: candidates,
                isComplete: isComplete, names: Dictionary(uniqueKeysWithValues: zip(candidates.map(\.token), names)),
                hasAllNames: hasAllNames)
        }
    }

    let looks: ManualLooks<QuickModeHint>
    private let state = Locked((searches: [Search](), ended: [UInt64]()))

    init(at desk: AnswerDesk) { looks = ManualLooks(at: desk) }

    var searches: [Search] { state.value.searches }
    /// The looks at a control before the pointer goes there, in order.
    var checks: [ManualLooks<QuickModeHint>.Check] { looks.checks }
    /// The sessions whose search the runtime has ended.
    var endedSessions: [UInt64] { state.value.ended }

    /// The newest search. The test fails if there is none.
    func latest(sourceLocation: SourceLocation = #_sourceLocation) throws -> Search {
        try #require(searches.last, "no controls are searched", sourceLocation: sourceLocation)
    }

    func discover(
        sessionGeneration: UInt64, scope: DesktopRect, area: DesktopRect?,
        completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void
    ) {
        state.update {
            $0.searches.append(Search(session: sessionGeneration, scope: scope, area: area, end: completion))
        }
    }

    func checks(for hint: QuickModeHint) -> TargetChecks { looks.checks(for: hint) }
    func cancel(sessionGeneration: UInt64) { state.update { $0.ended.append(sessionGeneration) } }
}
