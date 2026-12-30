import ApplicationServices
import Foundation
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// Quick Mode between the runtime and the search: which answer the runtime gets, and which search counts.
@MainActor
struct QuickModeProviderTests {
    private let page = ScrollingPage()
    private let provider: MacQuickModeProvider
    private var app: FakeTargetApp { page.app }

    init() {
        provider = MacQuickModeProvider(searcher: ControlSearcher(page.app, pageMotion: page.motion))
    }

    /// A search whose answer must have labels.
    private func labels() async throws -> QuickModeCatalogRequest {
        try #require(await provider.answer().labels)
    }

    // MARK: The answer

    /// The runtime finds a place for each label right there. That takes a while.
    @Test("The runtime gets one answer, with the labels and their names, and not on the main thread")
    func labelsAndNames() async throws {
        app.elements[2]?.title = "Save"
        let answers = Collector<RuntimeQuickModeDiscovery>(), isOnTheMainThread = Collector<Bool>()
        provider.discover(sessionGeneration: 3, scope: quickScope) {
            isOnTheMainThread.append(Thread.isMainThread)
            answers.append($0)
        }
        let labels = try #require(await answers.only()?.labels)
        #expect(labels.names == [labels.candidates[0].token: "Save"] && labels.hasAllNames)
        #expect(labels.sessionGeneration == 3 && labels.scope == ManualWindow.frame && labels.isComplete)
        #expect(isOnTheMainThread.values == [false])
    }

    /// Then a search by name must not take the only control that fits for the right one.
    @Test("If the app does not tell a name in time, the runtime learns that one is missing")
    func missingName() async throws {
        app.elements[2]?.title = "Save"
        app.onMessage = { if $1.question == .name { $0.clock.advance(by: $1.timeout) } }
        let labels = try await labels()
        #expect(labels.candidates.count == 1 && labels.names.isEmpty && !labels.hasAllNames)
    }

    /// Clicks go through the button in the first card. But after three others, nobody asks the page about that one.
    @Test("If a card without a label can have the typed name, that name selects nothing", arguments: [2, 3, 5])
    func nameOfACard(others: Int) async throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea")
        app.add(kAXButtonRole, DesktopRect(x: 300, y: 120, width: 100, height: 20), in: page, title: "Save")
        let cards = (0...others).map { index in
            let y = 150 + Double(index) * 60, name = index == 0 ? "Save" : "Card \(index)"
            let card = app.add("AXLink", DesktopRect(x: 300, y: y, width: 400, height: 50), in: page, title: name)
            app.add(kAXButtonRole, DesktopRect(x: 450, y: y + 10, width: 100, height: 30), in: card, title: "Open")
            return card
        }
        app.raise(page)
        app.layers?.removeAll { $0 == cards[0] + 1 }
        let provider = MacQuickModeProvider(searcher: ControlSearcher(app))
        let labels = try #require(await provider.answer().labels)
        #expect(labels.isComplete && labels.hasAllNames)
        let alphabet = QuickModeAlphabet(keys: GridKeyMatrix.defaults.keys)
        let typing = try QuickModeTypingState.begin(labels, alphabet: alphabet).get()
        for start in [["Slash"], ["Slash", "Slash"]] {
            var search = typing
            for key in start + ["S", "A", "V", "E"] { search = try #require(search.pressing(key)) }
            #expect(search.selectedHint == nil)
            #expect(search.result(of: try #require(search.search)) == .sameName)
        }
    }

    enum Obstacle: CaseIterable {
        case noControl, coveredControls, slowPart, onlyASlowPart, windowMoves, noWindow, otherDisplay
    }

    @Test("If labels are missing, the runtime learns why", arguments: Obstacle.allCases)
    func missingLabels(_ obstacle: Obstacle) async {
        switch obstacle {
        case .noControl: app.elements[1]?.children = []
        case .coveredControls: app.add()
        case .slowPart, .onlyASlowPart:
            app.work[app.add("AXToolbar", DesktopRect(x: 100, y: 100, width: 720, height: 30))] = FakeTargetApp.forever
            if obstacle == .onlyASlowPart { app.elements[1]?.children = [3] }
        case .windowMoves: app.onMessage = { if $1.question == .top { $0.move(1, by: 10) } }
        case .noWindow: app.focusedWindow = nil
        case .otherDisplay: app.move(1, by: 2_000)
        }
        let answer = await provider.answer()
        switch obstacle {
        case .noControl: #expect(answer == .empty)
        case .coveredControls: #expect(answer == .noLabelableControls)
        case .slowPart: #expect(answer.labels?.isComplete == false)
        case .onlyASlowPart: #expect(answer == .incomplete)
        case .windowMoves, .noWindow, .otherDisplay: #expect(answer == .windowChanged)
        }
    }

    /// While a window goes into full screen, macOS shows something else over it, and its app does not answer every
    /// question.
    @Test("If everything in the window is covered, it may be on its way to the front. So the search is repeated",
          arguments: [0, 950, 1_200], [true, false])
    func windowOnItsWay(milliseconds: UInt64, appAnswers: Bool) async {
        let clock = app.clock, end = clock.value + milliseconds * FakeTargetApp.millisecond
        let button = app.add(kAXButtonRole, DesktopRect(x: 300, y: 400, width: 70, height: 36)), cover = app.add()
        app.elements[button]?.isPlaceKnown = appAnswers
        app.onMessage = { app, _ in if clock.value >= end { app.elements[cover]?.frame = nil } }
        let answer = await provider.answer()
        #expect((answer.labels != nil) == (milliseconds < 1_000))
        if milliseconds > 1_000 { #expect(answer == (appAnswers ? .noLabelableControls : .incomplete)) }
    }

    @Test("If only some controls are covered, the labels of the others come after one search")
    func someCoveredControls() async throws {
        app.add(kAXButtonRole, DesktopRect(x: 300, y: 400, width: 70, height: 36))
        app.add(kAXGroupRole, DesktopRect(x: 290, y: 390, width: 90, height: 56))
        let start = app.clock.value
        #expect(try await labels().candidates.count == 1)
        #expect(app.clock.value - start < 100 * FakeTargetApp.millisecond)
    }

    @Test("The window can arrive in the middle of a search. Then it is repeated too, so that no label is missing",
          arguments: 0..<9)
    func windowArrivesDuringTheSearch(hitTests: Int) async throws {
        app.add(kAXButtonRole, DesktopRect(x: 300, y: 400, width: 70, height: 36))
        let cover = app.add()
        app.onMessage = { app, _ in if app.hitTests.count == hitTests { app.elements[cover]?.frame = nil } }
        #expect(try await labels().candidates.count == 2)
        #expect(app.elements[cover]?.frame == nil)
    }

    // MARK: Which search counts

    enum Moment: CaseIterable { case beforeTheQuestion, beforeTheSearch, duringTheSearch, duringTheNames }

    @Test("If the person closes Quick Mode, its search ends at once and has no answer", arguments: Moment.allCases)
    func sessionEnds(_ moment: Moment) async {
        app.elements[2]?.title = "Save"
        let answers = Collector<RuntimeQuickModeDiscovery>()
        let end: @Sendable () -> Void = { [provider] in provider.cancel(sessionGeneration: 1) }
        if moment == .beforeTheQuestion { end() }
        let last: FakeTargetApp.Question? = switch moment {
        case .duringTheSearch: .top
        case .duringTheNames: .name
        case .beforeTheQuestion, .beforeTheSearch: nil
        }
        app.onMessage = { if $1.question == last { end() } }
        provider.discover(sessionGeneration: 1, scope: quickScope) { answers.append($0) }
        if moment == .beforeTheSearch { end() }
        #expect(await answers.only() == .cancelled)
        #expect(app.messages.last?.question == last)
        app.onMessage = nil
        #expect(await provider.answer(session: 2).labels != nil)
    }

    @Test("A later search ends the one before, and it has labels")
    func laterSearch() async throws {
        let later = Collector<RuntimeQuickModeDiscovery>(), hook = Hook()
        app.onMessage = { _, _ in hook.pass() }
        hook.once(atPass: 5) { [provider] in
            provider.discover(sessionGeneration: 2, scope: quickScope) { later.append($0) }
        }
        #expect(await provider.answer(session: 1) == .cancelled)
        // The runtime can close the first session late, too.
        provider.cancel(sessionGeneration: 1)
        #expect(await later.only()?.labels != nil)
    }

    @Test("Before a click, the app is asked about the control of the label")
    func checks() async throws {
        let labels = try await labels()
        let hint = try #require(QuickModeTypingState.begin(labels).get().catalog.hints.first)
        let checks = provider.checks(for: hint)
        #expect(checks.look(.beforeThePress, hint.candidate.point) == .isThere && checks.isCurrent())
        page.move()
        #expect(checks.look(.beforeThePress, hint.candidate.point) == .hasChanged && !checks.isCurrent())
    }

    // MARK: Password fields

    @Test("If a password field gets the keyboard at any moment of the search, the runtime learns that and no name")
    func passwordDuringTheSearch() async throws {
        app.elements[2]?.title = "Save"
        let questions = Locked(0), firstYes = Locked(Int.max), messages = Locked(0)
        app.secureInput = { [unowned app] in
            messages.value = app.messages.count
            return questions.update { $0 += 1; return $0 } >= firstYes.value
        }
        #expect(try await labels().names.count == 1)
        let count = questions.value
        #expect(count > 2 && messages.value == app.messages.count, "the last question comes after the whole search")
        for question in 1...count {
            questions.value = 0
            firstYes.value = question
            #expect(await provider.answer() == .typingIsProtected && questions.value == question)
        }
    }
}

private extension MacQuickModeProvider {
    /// The answer to a search of the whole window.
    func answer(session: UInt64 = 1) async -> RuntimeQuickModeDiscovery {
        await withCheckedContinuation { continuation in
            discover(sessionGeneration: session, scope: quickScope) { continuation.resume(returning: $0) }
        }
    }
}
