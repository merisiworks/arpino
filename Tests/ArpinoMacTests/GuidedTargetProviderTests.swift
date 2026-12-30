import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Guided selection between the runtime and the search: what it offers, and which of its controls can be clicked.
@MainActor
struct GuidedTargetProviderTests {
    /// Two buttons, side by side in the chosen cell of the grid.
    private let app = FakeTargetApp.withButtons(2)
    private let provider: MacGuidedTargetProvider

    init() { provider = MacGuidedTargetProvider(searcher: ControlSearcher(app)) }

    private func query(
        _ attempt: UInt64 = 4, in cell: DesktopRect = DesktopRect(x: 100, y: 100, width: 100, height: 100)
    ) -> GuidedTargetQuery {
        GuidedTargetQuery(attempt: attempt, kind: .wholeCell, anchor: DesktopPoint(x: 150, y: 150), area: cell)
    }

    /// The first button, as attempt 4 offers it.
    private func button(attempt: UInt64 = 4) async throws -> GuidedTargetProposal {
        try #require(await provider.proposal(for: query(attempt)).choices?.first)
    }

    // MARK: The offer

    @Test("All controls in the cell are offered, and the answer says whether there can be more",
          arguments: [true, false])
    func offer(isComplete: Bool) async {
        if !isComplete {
            app.work[app.add(kAXListRole, DesktopRect(x: 100, y: 200, width: 400, height: 400))] = FakeTargetApp.forever
        }
        let offer = [120.0, 165].enumerated().map { ordinal, x in
            GuidedTargetProposal(
                attempt: 4, target: DesktopPoint(x: x + 15, y: 135),
                controlFrame: DesktopRect(x: x, y: 120, width: 30, height: 30),
                token: TargetCandidateToken(requestGeneration: 4, ordinal: UInt32(ordinal)))
        }
        #expect(await provider.proposal(for: query()) == .found(offer, isComplete: isComplete))
    }

    enum Obstacle: CaseIterable { case noControl, slowApp, noWindow, besideTheWindow, windowMoves }

    @Test("If there is nothing to offer, the runtime learns why", arguments: Obstacle.allCases)
    func nothing(_ obstacle: Obstacle) async {
        var cell = DesktopRect(x: 100, y: 100, width: 100, height: 100)
        switch obstacle {
        case .noControl: app.elements[1]?.children = []
        case .slowApp: app.work = [2: FakeTargetApp.forever, 3: FakeTargetApp.forever]
        case .noWindow: app.focusedWindow = nil
        case .besideTheWindow: cell = DesktopRect(x: 0, y: 0, width: 100, height: 100)
        case .windowMoves: app.onMessage = { if $1.question == .top { $0.move(1, by: 1) } }
        }
        let expected: GuidedTargetQueryOutcome = switch obstacle {
        case .noControl: .noCandidate
        case .slowApp: .incomplete
        case .noWindow, .windowMoves: .unavailable
        case .besideTheWindow: .outsideFrontWindow
        }
        #expect(await provider.proposal(for: query(in: cell)) == expected)
    }

    // MARK: Attempts

    @Test("An attempt that has ended, or that is older than another one, gets no search")
    func endedAttempts() async throws {
        let proposal = try await button(attempt: 5), questions = app.messages.count
        #expect(await provider.proposal(for: query(4)) == .unavailable)
        provider.cancel(attempt: 4)
        provider.cancel(attempt: 7)
        #expect(await provider.proposal(for: query(7)) == .unavailable)
        #expect(provider.checks(for: proposal).look(.beforeThePress, proposal.target) == .hasChanged)
        #expect(app.messages.count == questions)
    }

    @Test("An attempt can end before its search starts and during it", arguments: [true, false])
    func attemptEndsEarly(beforeTheSearch: Bool) async {
        let answers = Collector<GuidedTargetQueryOutcome>()
        app.onMessage = { [provider] in if $1.question == .top { provider.cancel(attempt: 4) } }
        provider.propose(query()) { answers.append($0) }
        if beforeTheSearch { provider.cancel(attempt: 4) }
        #expect(await answers.only() == .unavailable)
        #expect(app.asked(.top).count == (beforeTheSearch ? 0 : 1))
    }

    // MARK: The look before a click

    @Test("There is no click if it would reach another window, of the same app or of another one",
          arguments: [true, false])
    func otherWindowOnTop(isOfTheSameApp: Bool) async throws {
        let button = try await button(), checks = provider.checks(for: button)
        let place = DesktopRect(x: 150, y: 150, width: 10, height: 10)
        let window = isOfTheSameApp ? app.addPanel(place) : app.addNotification(place)
        #expect(checks.look(.beforeThePress, button.target) == .isThere, "it lies beside the control")
        app.elements[window]?.frame = DesktopRect(x: 130, y: 130, width: 10, height: 10)
        #expect(checks.look(.beforeThePress, button.target) == .hasChanged)
    }
}
