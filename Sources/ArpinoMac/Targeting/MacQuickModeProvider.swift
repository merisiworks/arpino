import ArpinoCore
import Foundation

/// Quick Mode: finds the controls that get a label, and looks once more at the one that the pointer acts on.
///
/// The provider only answers. The runtime decides about the click and sends it.
public final class MacQuickModeProvider: RuntimeQuickModeProviding {
    private let searcher: ControlSearcher

    /// - Parameter asksChromiumApps: Whether the person lets Arpino ask an app to describe its pages.
    public convenience init(pageMotion: PageMotion, asksChromiumApps: @escaping @MainActor () -> Bool) {
        self.init(searcher: ControlSearcher(pageMotion: pageMotion, asksChromiumApps: asksChromiumApps))
    }

    init(searcher: ControlSearcher) { self.searcher = searcher }

    public func discover(
        sessionGeneration: UInt64, scope: DesktopRect, area: DesktopRect?,
        completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void
    ) {
        guard searcher.begin(sessionGeneration) else { return completion(.cancelled) }
        Task(priority: .userInitiated) { completion(await find(sessionGeneration, on: scope, in: area)) }
    }

    public func checks(for hint: QuickModeHint) -> TargetChecks { searcher.checks(for: hint.candidate.token) }

    public func cancel(sessionGeneration: UInt64) { searcher.end(sessionGeneration) }

    // MARK: The search

    @MainActor
    private func find(
        _ session: UInt64, on display: DesktopRect, in area: DesktopRect?
    ) async -> RuntimeQuickModeDiscovery {
        do throws(SearchFailure) {
            let found = try await search(session, for: .labels(display: display, area: area ?? display))
            guard !found.controls.isEmpty else {
                guard found.isComplete else { return .incomplete }
                return found.hasCoveredControl ? .noLabelableControls : .empty
            }
            guard let scope = found.windowFrame.intersection(display) else { return .windowChanged }
            // That can have begun after the names were read. Then the runtime must not get them.
            guard !searcher.reads.secureInputIsActive() else { return .typingIsProtected }
            return .complete(QuickModeCatalogRequest(
                sessionGeneration: session, requestGeneration: session, scope: scope, candidates: found.controls,
                isComplete: found.isComplete, names: found.names, outerNames: found.outerNames,
                hasAllNames: found.hasAllNames))
        } catch {
            return switch error {
            case .cancelled: .cancelled
            case .typingIsProtected: .typingIsProtected
            case .noWindow, .outsideWindow, .windowChanged: .windowChanged
            }
        }
    }

    /// While a window goes into full screen, it is in its last place at once, but for about half a second macOS shows
    /// something else over all of it. That can also end in the middle of a search. So this looks again until the window
    /// must have arrived.
    @MainActor
    private func search(
        _ session: UInt64, for goal: SearchGoal
    ) async throws(SearchFailure) -> ControlSearcher.Answer {
        let start = searcher.now()
        while true {
            let found = try await searcher.search(session, for: goal)
            // Meanwhile the app can also leave questions without an answer, so an incomplete search counts too.
            let isOnItsWay = found.isUncovered || found.hasCoveredControl && found.controls.isEmpty
            guard isOnItsWay, searcher.now() &- start < Self.longestArrival else { return found }
            await searcher.sleep(100_000_000)
        }
    }

    static let longestArrival: UInt64 = 1_000_000_000
}
