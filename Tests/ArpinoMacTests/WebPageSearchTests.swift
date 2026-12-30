import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// The search in a web page. A page can have a hundred thousand elements, so the browser is asked for those in view.
struct WebPageSearchTests {
    /// A browser window with a button in its toolbar (2) and an empty page (3).
    private func browser(isFromChromium: Bool = false) -> FakeTargetApp {
        let app = FakeTargetApp.withButtons(1)
        app.isFromChromium = isFromChromium
        app.add("AXWebArea", Self.content)
        return app
    }

    /// Below the toolbar.
    private static let content = DesktopRect(x: 100, y: 200, width: 1_600, height: 900)

    /// A row of the page. It can lie below the window.
    private func row(_ index: Int) -> DesktopRect {
        DesktopRect(x: 200, y: 210 + Double(index) * 30, width: 100, height: 20)
    }

    // MARK: One question for the whole page

    @Test("One question gives everything in view, however long the page is, and only these elements are asked more")
    func longPage() throws {
        let app = browser(), article = app.add(in: 3)
        let links = (0..<30_000).map { app.add("AXLink", row($0), in: article) }
        let found = try app.labels()
        #expect(found.numbers == [2] + links.prefix(30) && found.isComplete)
        #expect(app.asked(.visibleElements) == [3] && app.asked(.children) == [1, 2])
        #expect(Set(app.asked(.facts)).isDisjoint(with: links[30...]))
    }

    /// WebKit takes a missing limit as zero, and a key with a mistake matches everything.
    @Test("The question is the one that browsers know")
    func question() throws {
        let expected: NSDictionary = [
            "AXDirection": "AXDirectionNext", "AXResultsLimit": 5_000, "AXVisibleOnly": true,
            "AXSearchKey": ["AXAnyTypeSearchKey"],
        ]
        #expect(LiveAccessibilityReads.visibleSearch as NSDictionary == expected)
    }

    @Test("Elements that come twice or lie outside do not matter, and 5,000 answers mean that some are missing",
          arguments: [(3, true), (4_997, false)])
    func answers(count: Int, isComplete: Bool) throws {
        let app = browser(), link = app.add("AXLink", row(0), in: 3), below = app.add("AXLink", row(50), in: 3)
        let text = app.add(kAXStaticTextRole, row(1), in: 3)
        app.pageAnswers[3] = [link, below, text] + Array(repeating: link, count: count)
        let found = try app.labels()
        #expect(found.numbers == [2, link] && found.isComplete == isComplete)
    }

    @Test("If the page does not tell where a control is, the answer says that it is missing")
    func controlWithoutAPlace() throws {
        let app = browser(), link = app.add("AXLink", row(0), in: 3), other = app.add("AXLink", row(1), in: 3)
        app.elements[other]?.isPlaceKnown = false
        let found = try app.labels()
        #expect(found.numbers == [2, link] && !found.isComplete)
    }

    @Test("If an element in view does not answer, the answer says that something can be missing")
    func silentElement() throws {
        let app = browser(), other = app.add("AXLink", row(0), in: 3), link = app.add("AXLink", row(1), in: 3)
        app.onMessage = { app, message in
            if message.element == other, message.question == .facts { app.clock.advance(by: message.timeout) }
        }
        let found = try app.labels()
        #expect(found.numbers == [2, link] && !found.isComplete)
    }

    /// Only the group around a page in Safari has a page that nobody lists.
    @Test("An empty group that does not say whether it shows a page is asked twice. Then something can be missing")
    func unknownWebView() throws {
        let app = FakeTargetApp.withButtons(1), group = app.add(kAXGroupRole, Self.content)
        app.layers = [2, 1]
        app.failing = [.isWebView]
        let found = try app.labels()
        #expect(found.numbers == [2] && !found.isComplete && app.asked(.isWebView) == [group, group])
    }

    /// macOS does not document the question, so an app with a page does not have to know it.
    @Test("If a page does not answer the question, each element is asked for the ones in it. The labels are the same",
          arguments: [true, false])
    func pageWithoutTheQuestion(isElectronApp: Bool) throws {
        let app = browser(isFromChromium: isElectronApp), group = app.add(in: 3)
        if isElectronApp { app.pageDescription = .ofElectron }
        app.add(kAXStaticTextRole, row(0), in: group)
        let button = app.add(kAXButtonRole, row(1), in: group), styled = app.add(kAXGroupRole, row(2), in: group)
        app.elements[styled]?.styles = ["clickable-icon"]
        let option = app.add(kAXStaticTextRole, in: app.add(in: app.add(kAXListRole, row(3), in: group)))
        let folder = app.add(kAXRowRole, row(4), in: group, subrole: kAXOutlineRowSubrole)
        let link = app.add("AXLink", in: folder), last = app.add(kAXCheckBoxRole, row(5), in: 3)
        app.add("AXLink", row(50), in: 3)
        let expected = [2, button] + (isElectronApp ? [styled] : []) + [option, link, last]
        for knowsQuestion in [true, false] {
            app.pagesWithoutSearch = knowsQuestion ? [] : [3]
            let found = try app.labels()
            #expect(found.numbers == expected && found.isComplete)
        }
    }

    @Test("If an element does not answer then, only what is in it is missing, and the overlay says that",
          arguments: [FakeTargetApp.Question.facts, .children])
    func elementWithoutAnAnswer(question: FakeTargetApp.Question) throws {
        let app = browser(), group = app.add(kAXGroupRole, row(0), in: 3)
        app.add("AXLink", in: group)
        let link = app.add("AXLink", row(1), in: 3)
        app.pagesWithoutSearch = [3]
        app.onMessage = { app, message in
            if message.element == group, message.question == question { app.clock.advance(by: message.timeout) }
        }
        let found = try app.labels()
        #expect(found.numbers == [2, link] && !found.isComplete)
    }

    @Test("Then too, a tree that leads back to its beginning is searched once")
    func circle() throws {
        let app = browser(), group = app.add(in: 3), link = app.add("AXLink", row(0), in: group)
        app.elements[group]?.children += [3, group, link]
        app.pagesWithoutSearch = [3]
        app.layers = [link, 2]
        let found = try app.labels()
        #expect(found.numbers == [2, link] && found.isComplete)
        #expect(app.asked(.children) == [1, 2, 3, group, link])
    }

    @Test("A page that takes all the time does not take the labels of the toolbar", arguments: [
        (1_000, true), (3_600_000, false),
    ])
    func slowPage(milliseconds: UInt64, isInTime: Bool) throws {
        let app = browser(), link = app.add("AXLink", row(0), in: 3)
        // The rest of the window comes after the page.
        let button = app.add(kAXButtonRole, DesktopRect(x: 500, y: 120, width: 30, height: 30))
        app.work[3] = milliseconds * FakeTargetApp.millisecond
        let time = try app.time {
            let found = try app.labels()
            #expect(found.numbers == [2, button] + (isInTime ? [link] : []) && found.isComplete == isInTime)
        }
        #expect(time <= ControlSearch.longestSearch)
    }

    // MARK: Buttons that only their style tells

    /// The names of the styles are those of Obsidian.
    @Test("In an app built on Chromium, a group is a button if its style says that it can be clicked", arguments: [
        ("AXApplicationGroup", ["tree-item-self", "is-clickable"], true),
        ("AXApplicationGroup", ["workspace-tab-header", "tappable"], true),
        (nil, ["status-bar-item", "mod-Clickable"], true),
        ("AXEmptyGroup", ["workspace-tab-header-inner-close-button"], true),
        ("AXApplicationGroup", ["button-group"], false),
        ("AXEmptyGroup", ["cm-line"], false), (nil, [], false),
    ] as [(String?, [String], Bool)])
    func style(subrole: String?, styles: [String], isButton: Bool) throws {
        let app = browser(isFromChromium: true)
        app.pageDescription = .ofElectron
        let group = app.add(kAXGroupRole, row(0), in: 3, subrole: subrole)
        app.elements[group]?.styles = styles
        app.add(kAXStaticTextRole, row(0), in: group)
        let found = try app.labels()
        #expect(found.numbers == [2] + (isButton ? [group] : []) && found.isComplete)
        #expect(app.asked(.styles) == [group])
        // Without a request the page can be there too, for example if a screen reader has asked for it.
        #expect(try app.search(for: .labels(display: quickScope, area: quickScope), asksChromiumApps: false)
            .found.numbers == found.numbers)
        app.pageDescription = .atFirstQuestion
        #expect(try app.labels().numbers == [2])
        #expect(app.asked(.styles) == [group, group])
    }

    /// There can be a second button with the same name.
    @Test("If a group that can be a button does not tell its place, the answer says that something is missing",
          arguments: [(["clickable-icon"], false), (["cm-line"], true), (nil, false)] as [([String]?, Bool)])
    func styledGroupWithoutAPlace(styles: [String]?, isComplete: Bool) throws {
        let app = browser(isFromChromium: true), group = app.add(kAXGroupRole, row(0), in: 3)
        app.pageDescription = .ofElectron
        if let styles { app.elements[group]?.styles = styles } else { app.failing = [.styles] }
        app.elements[group]?.isPlaceKnown = false
        let found = try app.labels()
        #expect(found.numbers == [2] && found.isComplete == isComplete && app.asked(.styles) == [group])
        // In a browser, no style tells that something is a button.
        app.pageDescription = .atFirstQuestion
        #expect(try app.labels().isComplete)
    }

    // MARK: A page that is not there yet

    /// The page appears so many milliseconds after the first question. If the search is over by then, the test clears
    /// the hook.
    private func showPage(
        of app: FakeTargetApp, after milliseconds: UInt64, _ add: @escaping @Sendable (FakeTargetApp) -> Void
    ) -> Hook {
        let start = app.clock.value, page = Hook()
        page.once { [unowned app] in add(app) }
        app.onMessage = { app, _ in
            if app.clock.value >= start + milliseconds * FakeTargetApp.millisecond { page.pass() }
        }
        return page
    }

    @Test("Safari describes the page of a new tab only after the first question. The search waits 0.2 seconds for it",
          arguments: [(60, true), (900, false)])
    func newTabInSafari(milliseconds: UInt64, isInTime: Bool) throws {
        let app = FakeTargetApp.withButtons(1), view = app.add(in: app.add(kAXScrollAreaRole, Self.content))
        app.webViews = [view]
        let place = row(0)
        let page = showPage(of: app, after: milliseconds) {
            $0.add("AXLink", place, in: $0.add("AXWebArea", in: view))
        }
        let found = try app.labels()
        #expect(found.numbers == (isInTime ? [2, 6] : [2]) && found.isComplete == isInTime)
        if !isInTime { page.clear() }
        // An empty group that is no web view has nothing to wait for.
        let other = FakeTargetApp.withButtons(1), start = other.clock.value
        other.add(kAXGroupRole, Self.content)
        #expect(try other.labels().isComplete)
        #expect(other.clock.value - start < 20 * FakeTargetApp.millisecond)
    }

    /// Whether the page is an empty web area at first or no element at all depends on the version of the browser.
    @Test("Chrome and Electron apps describe a page only after a question. The search waits up to 1.6 seconds for it",
          arguments: [(300, true), (5_000, false)], [true, false])
    func pageOfChrome(_ page: (milliseconds: UInt64, isInTime: Bool), isEmptyAtFirst: Bool) throws {
        for description in [PageDescription.atFirstQuestion, .ofElectron, .never] {
            let app = FakeTargetApp.withButtons(1)
            app.isFromChromium = true
            app.pageDescription = description
            if isEmptyAtFirst { app.add("AXWebArea", Self.content) }
            let place = row(0), content = Self.content
            let hook = showPage(of: app, after: page.milliseconds) {
                $0.add("AXLink", place, in: isEmptyAtFirst ? 3 : $0.add("AXWebArea", content))
            }
            let start = app.clock.value
            let answer = try app.search(for: .labels(display: quickScope, area: quickScope))
            if !page.isInTime { hook.clear() }
            #expect(answer.found.numbers == (page.isInTime ? [2, 4] : [2]))
            #expect(answer.found.isComplete == page.isInTime && answer.missesPage == !page.isInTime)
            #expect(app.asked(.requestPages) == (description == .ofElectron && !page.isInTime ? [0] : []))
            #expect(app.clock.value - start <= ControlSearch.longestSearch)
        }
    }

    /// Firefox describes even its own buttons only after the first question.
    @Test("A window of Firefox looks empty at first. The search waits for its page, but only once in vain",
          arguments: [(300, true), (5_000, false)])
    func emptyWindow(milliseconds: UInt64, isInTime: Bool) throws {
        let app = FakeTargetApp.withButtons(0), place = row(0), content = Self.content
        app.pageDescription = .afterAMoment
        let page = showPage(of: app, after: milliseconds) {
            $0.add(kAXButtonRole, DesktopRect(x: 120, y: 120, width: 30, height: 30))
            $0.add("AXLink", place, in: $0.add("AXWebArea", content))
        }
        let goal = SearchGoal.labels(display: quickScope, area: quickScope)
        let answer = try app.search(for: goal)
        if !isInTime { page.clear() }
        #expect(answer.found.numbers == (isInTime ? [2, 4] : []) && answer.found.isComplete == isInTime)
        #expect(answer.missesPage == !isInTime)
        let start = app.clock.value
        _ = try app.search(for: goal, waitsForPage: false)
        #expect(app.clock.value - start < 100 * FakeTargetApp.millisecond)
    }

    /// Nothing in such a window of an Electron app tells that it comes from Chromium. Chrome has small windows with
    /// nothing but a page too.
    @Test("A window that has only the buttons in its title bar misses its page", arguments: [true, false])
    func windowWithoutControls(isFromChrome: Bool) throws {
        let app = FakeTargetApp.withButtons(1), place = row(0), content = Self.content
        app.elements[2]?.subrole = kAXCloseButtonSubrole
        app.elements[1]?.subrole = nil
        app.isFromChromium = isFromChrome
        app.pageDescription = isFromChrome ? .atFirstQuestion : .ofElectron
        _ = showPage(of: app, after: 300) { $0.add("AXLink", place, in: $0.add("AXWebArea", content)) }
        let found = try app.labels()
        #expect(found.numbers == [2, 4] && found.isComplete)
    }

    /// VS Code takes a program with this request for a screen reader, and turns off parts of its editor.
    @Test("An Electron app gets one second to describe its page before the request. Spotify gets the request at once",
          arguments: [(.ofElectron, 1_000), (.ofSpotify, 0)] as [(PageDescription, UInt64)], [true, false])
    func request(_ app: (description: PageDescription, patience: UInt64), isAllowed: Bool) throws {
        let fake = FakeTargetApp.withButtons(1), place = row(0), content = Self.content
        fake.isFromChromium = true
        fake.pageDescription = app.description
        let start = fake.clock.value, request = Locked<UInt64?>(nil), hook = Hook()
        hook.once { [unowned fake] in fake.add("AXLink", place, in: fake.add("AXWebArea", content)) }
        fake.onMessage = { fake, message in
            let time = (fake.clock.value - start) / FakeTargetApp.millisecond
            if message.question == .requestPages { request.value = time }
            // The page comes a moment after the request.
            if let request = request.value, time >= request + 200 { hook.pass() }
        }
        let answer = try fake.search(for: .labels(display: quickScope, area: quickScope), asksChromiumApps: isAllowed)
        #expect(answer.found.numbers == (isAllowed ? [2, 4] : [2]) && answer.missesPage == !isAllowed)
        #expect(fake.asked(.requestPages) == (isAllowed ? [0] : []))
        #expect(request.value.map { (app.patience...app.patience + 100).contains($0) } ?? !isAllowed)
        if !isAllowed { hook.clear() }
    }

    @Test("If the search does not wait, it still asks for the page. Then the next search can find it")
    func requestWithoutWaiting() throws {
        let app = FakeTargetApp.withButtons(1), start = app.clock.value
        app.isFromChromium = true
        app.pageDescription = .ofElectron
        let goal = SearchGoal.labels(display: quickScope, area: quickScope)
        let answer = try app.search(for: goal, waitsForPage: false)
        #expect(answer.missesPage && app.asked(.requestPages) == [0])
        #expect(app.clock.value - start < 100 * FakeTargetApp.millisecond)
    }

    enum WithoutPage: CaseIterable { case alertOfElectron, menuOfElectron, menuOfFirefox, menuOfChrome, bubbleOfChrome }

    @Test("An alert of an Electron app has no page, and neither has a bubble of Chrome or a menu. Nobody waits for one",
          arguments: WithoutPage.allCases)
    func windowWithoutPage(_ window: WithoutPage) throws {
        let app = FakeTargetApp.withButtons(1)
        app.isFromChromium = window == .menuOfChrome || window == .bubbleOfChrome
        switch window {
        case .alertOfElectron, .menuOfElectron: app.pageDescription = .ofElectron
        case .menuOfFirefox: app.pageDescription = .afterAMoment
        case .menuOfChrome: break
        case .bubbleOfChrome: app.elements[1]?.subrole = "AXUnknown"
        }
        var control = 2
        if ![.alertOfElectron, .bubbleOfChrome].contains(window) {
            control = app.add(kAXMenuItemRole, in: app.addMenu(row(0)))
        }
        let start = app.clock.value, answer = try app.search(for: .labels(display: quickScope, area: quickScope))
        #expect(answer.found.numbers == [control] && answer.found.isComplete && !answer.missesPage)
        #expect(app.asked(.requestPages).isEmpty)
        #expect(app.clock.value - start < 100 * FakeTargetApp.millisecond)
    }
}
