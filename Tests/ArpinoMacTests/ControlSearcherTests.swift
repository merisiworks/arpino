import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Which search counts, when it begins, and how often it waits for a web page.
@MainActor
struct ControlSearcherTests {
    private let app = FakeTargetApp.withButtons(2)

    /// The next search, for labels.
    private func search(_ number: UInt64, with searcher: ControlSearcher) async throws -> ControlSearcher.Answer {
        #expect(searcher.begin(number))
        return try await searcher.search(number, for: .labels(display: quickScope, area: quickScope))
    }

    /// The middle of the first button.
    private static let point = DesktopPoint(x: 135, y: 135)

    private func isThere(_ control: TargetCandidateToken, _ searcher: ControlSearcher) -> Bool {
        searcher.checks(for: control).look(.beforeThePress, Self.point) == .isThere
    }

    // MARK: The numbers

    @Test("A later search ends the one before, and that one cannot begin again")
    func laterSearch() {
        let searcher = ControlSearcher(app)
        #expect(searcher.begin(1) && searcher.isCurrent(1))
        #expect(searcher.begin(2) && searcher.isCurrent(2))
        #expect(!searcher.isCurrent(1))
        #expect(!searcher.begin(1) && searcher.isCurrent(2))
    }

    @Test("The runtime can end a search before it has begun. Then this one and the searches before it never begin")
    func endsBeforeItBegins() {
        let searcher = ControlSearcher(app)
        searcher.end(3)
        #expect(!searcher.begin(2) && !searcher.begin(3))
        #expect(searcher.begin(4) && searcher.isCurrent(4))
        searcher.end(3)
        #expect(searcher.isCurrent(4))
        searcher.end(4)
        #expect(!searcher.isCurrent(4) && !searcher.begin(4))
    }

    // MARK: A page that moves

    enum Movement: CaseIterable { case none, endsLater, endedLongAgo, neverEnds }

    /// The labels of a moving page would not lie on their controls, and a click would be refused.
    @Test("A page is searched when it stands still, but after two seconds also if it still moves",
          arguments: Movement.allCases)
    func movingPage(_ movement: Movement) async throws {
        let clock = app.clock, motion = PageMotion(now: { clock.value }), frame = 16 * FakeTargetApp.millisecond
        if movement != .none { motion.noteMove() }
        if movement == .endedLongAgo { clock.advance(by: PageMotion.pause) }
        let start = clock.value
        let end = switch movement {
        case .none, .endedLongAgo: start
        case .endsLater: start + 600 * FakeTargetApp.millisecond
        case .neverEnds: UInt64.max
        }
        let searcher = ControlSearcher(app, pageMotion: motion, sleep: { time in
            // While the time passes, the page moves with every frame.
            let awake = clock.value + time
            while clock.value < awake {
                clock.advance(by: min(frame, awake - clock.value))
                if clock.value <= end { motion.noteMove() }
            }
        })
        let begin = Locked<UInt64?>(nil)
        app.onMessage = { app, _ in begin.update { $0 = $0 ?? app.clock.value } }
        let button = try await search(1, with: searcher).controls[0].token
        let waited = try #require(begin.value) - start
        switch movement {
        case .none, .endedLongAgo: #expect(waited == 0)
        case .endsLater:
            let rest = end - start + PageMotion.pause
            #expect(waited > rest - frame && waited <= rest)
        case .neverEnds: #expect(waited == PageMotion.longestWait)
        }
        // While it moves, no click is allowed.
        #expect(isThere(button, searcher) == (movement != .neverEnds))
    }

    enum Typing: CaseIterable {
        case letterInATextField, letterInATextArea, letterInAComboBox, letterElsewhere, letterNowhere
        case arrowKeyInATextField, letterAfterScrolling, letterInAnAppThatHangs
    }

    @Test("Somebody who types in a text field need not wait. Elsewhere, a letter can be a command that moves the page",
          arguments: Typing.allCases)
    func typing(_ typing: Typing) async throws {
        let clock = app.clock, motion = PageMotion(now: { clock.value })
        switch typing {
        case .letterNowhere: break
        case .letterElsewhere: app.focusedElement = app.add("AXWebArea")
        case .letterInATextArea: app.focusedElement = app.add(kAXTextAreaRole)
        case .letterInAComboBox: app.focusedElement = app.add(kAXComboBoxRole)
        default: app.focusedElement = app.add(kAXTextFieldRole)
        }
        if typing == .letterInAnAppThatHangs { app.work[0] = 300 * FakeTargetApp.millisecond }
        if typing == .letterAfterScrolling { motion.noteMove() }
        for isDown in [true, false] { _ = motion.noteKey(38, isDown: isDown, writes: typing != .arrowKeyInATextField) }
        let start = clock.value, begin = Locked<UInt64?>(nil)
        app.onMessage = { app, message in
            if message.question == .window { begin.update { $0 = $0 ?? app.clock.value } }
        }
        _ = try await search(1, with: ControlSearcher(app, pageMotion: motion))
        let waited = try #require(begin.value) - start
        switch typing {
        case .letterInATextField, .letterInATextArea, .letterInAComboBox:
            #expect(waited < 10 * FakeTargetApp.millisecond)
        case .letterInAnAppThatHangs:
            #expect(waited > 300 * FakeTargetApp.millisecond && waited < PageMotion.pause)
        case .letterElsewhere, .letterNowhere, .arrowKeyInATextField, .letterAfterScrolling:
            #expect(waited >= PageMotion.pause && waited < PageMotion.pause + 10 * FakeTargetApp.millisecond)
        }
    }

    @Test("A search that ends while it waits asks the app nothing")
    func endDuringTheWait() async {
        let clock = app.clock, motion = PageMotion(now: { clock.value }), end = Hook()
        motion.noteMove()
        let searcher = ControlSearcher(app, pageMotion: motion, sleep: { _ in end.pass() })
        end.once { searcher.end(1) }
        await #expect(throws: SearchFailure.cancelled) { try await search(1, with: searcher) }
        #expect(app.messages.isEmpty)
    }

    /// The search before this one ends after the message that it waits for, and one message can take long.
    @Test("A search that waits for the end of the one before still has all of its time")
    func turnOfASearch() async throws {
        let message = PausePoint(), hook = Hook(), begins = Locked(0)
        app.onMessage = { _, _ in hook.pass() }
        hook.once { message.stop() }
        let searcher = ControlSearcher(app, ownWindows: { _ in
            begins.increment()
            return []
        })
        let first = Task { try await search(1, with: searcher) }
        #expect(await eventually { hook.runs == 1 })
        let second = Task { try await search(2, with: searcher) }
        #expect(await eventually { begins.value == 2 })
        app.clock.advance(by: ControlSearch.longestSearch)
        message.resume()
        await #expect(throws: SearchFailure.cancelled) { try await first.value }
        let answer = try await second.value
        #expect(answer.controls.count == 2 && answer.isComplete)
    }

    // MARK: The controls of a search

    @Test("Each control has its search and its place in the order as its number")
    func answer() async throws {
        let answer = try await search(7, with: ControlSearcher(app))
        #expect(answer.windowFrame == quickScope && answer.isComplete)
        #expect(answer.controls == [120.0, 165].enumerated().map { ordinal, x in
            TargetCandidate(
                token: TargetCandidateToken(requestGeneration: 7, ordinal: UInt32(ordinal)), role: .button,
                frame: DesktopRect(x: x, y: 120, width: 30, height: 30), point: DesktopPoint(x: x + 15, y: 135))
        })
    }

    @Test("Only the controls of the last search are known, and none after the search has ended")
    func lastSearch() async throws {
        let searcher = ControlSearcher(app)
        let first = try await search(1, with: searcher).controls[0].token
        #expect(isThere(first, searcher))
        let second = try await search(2, with: searcher).controls[0].token
        #expect(!isThere(first, searcher) && isThere(second, searcher))
        #expect(!isThere(TargetCandidateToken(requestGeneration: 2, ordinal: 2), searcher))

        searcher.end(1)
        #expect(isThere(second, searcher), "the end of an earlier search does not matter")
        searcher.end(2)
        let questions = app.messages.count
        #expect(!isThere(second, searcher))
        #expect(app.messages.count == questions, "the app is not even asked")
    }

    /// The key of Free Mode closes Quick Mode, and the next key can still drag the chosen control.
    @Test("What was asked for while the search counted still works after its end")
    func looksAfterTheEnd() async throws {
        let searcher = ControlSearcher(app)
        app.elements[2]?.title = "Save"
        let answer = try await search(1, with: searcher), control = answer.controls[0].token
        #expect(answer.names == [control: "Save"])
        let checks = searcher.checks(for: control)
        searcher.end(1)
        _ = try await search(2, with: searcher)
        #expect(checks.look(.beforeTheMove, Self.point) == .isThere)
        app.elements[2]?.title = "Send"
        #expect(checks.look(.beforeTheMove, Self.point) == .hasChanged)
    }

    @Test("Without an app in front there is nothing to search")
    func noAppInFront() async {
        app.isInFront = false
        await #expect(throws: SearchFailure.noWindow) { try await search(1, with: ControlSearcher(app)) }
        #expect(app.messages.map(\.question) == [.focusedApplication])
    }

    @Test("The app is asked away from the main thread")
    func queue() async throws {
        let isOnTheMainThread = Collector<Bool>()
        app.onMessage = { _, _ in isOnTheMainThread.append(Thread.isMainThread) }
        _ = try await search(1, with: ControlSearcher(app))
        #expect(isOnTheMainThread.values.count == app.messages.count)
        #expect(!isOnTheMainThread.values.contains(true))
    }

    // MARK: A page that is missing

    /// They wait again when there was a page meanwhile, or when the person has changed the setting. Chrome takes the
    /// description of a tab away after a while in the background, so a page can be missing again later.
    @Test("After a search has waited for a page in vain, the next ones do not wait for a minute")
    func missingPage() async throws {
        app.isFromChromium = true
        let clock = app.clock, asksChromiumApps = Locked(false)
        let searcher = ControlSearcher(app, asksChromiumApps: { asksChromiumApps.value })
        func waits(_ number: UInt64) async throws -> Bool {
            let start = clock.value
            _ = try await search(number, with: searcher)
            return clock.value - start > 1_000 * FakeTargetApp.millisecond
        }
        #expect(try await waits(1))
        #expect(try await !waits(2))
        let page = app.add("AXWebArea")
        app.add(kAXStaticTextRole, in: page)
        #expect(try await !waits(3))
        app.elements[1]?.children.removeLast()
        #expect(try await waits(4))

        clock.advance(by: 57_000 * FakeTargetApp.millisecond)
        #expect(try await !waits(5))
        clock.advance(by: 3_000 * FakeTargetApp.millisecond)
        #expect(try await waits(6))
        #expect(try await !waits(7))
        asksChromiumApps.value = true
        #expect(try await waits(8))
        #expect(try await !waits(9))
    }
}
