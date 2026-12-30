import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// When the pointer acts on a control, Arpino asks its app once more. Then everything must be as the search has found
/// it.
@MainActor
struct ControlLookTests {
    private typealias Moment = TargetChecks.Moment

    nonisolated private static let moments = [Moment.beforeTheMove, .beforeThePress]
    private static let place = DesktopRect(x: 300, y: 300, width: 200, height: 20)

    /// The questions about a found control. The pointer goes to the point that the search has found, or to another
    /// place.
    private struct Checks {
        let checks: TargetChecks
        let point: DesktopPoint

        func look(_ moment: Moment, at place: DesktopPoint? = nil) -> TargetChecks.Answer {
            checks.look(moment, place ?? point)
        }
        func isCurrent() -> Bool { checks.isCurrent() }
    }

    /// The questions about a control that a search has just found. Without a number, it is the first one.
    private func checks(
        _ control: Int = 0, in app: FakeTargetApp, pageMotion: PageMotion? = nil,
        ownWindows: @escaping @Sendable (UInt64) -> [DesktopRect]? = { _ in [] }
    ) async throws -> Checks {
        let clock = app.clock, motion = pageMotion ?? PageMotion(now: { clock.value })
        let searcher = ControlSearcher(app, pageMotion: motion, ownWindows: ownWindows)
        try #require(searcher.begin(1))
        let found = try await searcher.search(1, for: .labels(display: quickScope, area: quickScope))
            .controls[control]
        return Checks(checks: searcher.checks(for: found.token), point: found.point)
    }

    // MARK: The control

    @Test("A look asks only about the one control, so it takes a few messages in any window", arguments: moments)
    private func largeWindow(moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(3)
        let list = app.add(kAXListRole, DesktopRect(x: 100, y: 200, width: 1_600, height: 900))
        for _ in 0..<3_000 { app.add(kAXStaticTextRole, in: list) }
        app.messageCost = FakeTargetApp.millisecond / 20
        app.elements[2]?.title = "Save"
        let checks = try await checks(in: app), before = app.messages.count
        #expect(checks.look(moment) == .isThere)
        #expect(app.messages.count - before < 12)
    }

    enum Change: CaseIterable {
        case role, subrole, disabled, enabledIsUnknown, moved, movedAway, larger, hasNoFrame, gone, slow
        case covered, coveredByAnotherApp, otherControlInIt, nothingAtItsPoint
        case otherWindowInFront, noWindowInFront, otherAppInFront, menuOpened, windowMoved

        func answer(at moment: TargetChecks.Moment) -> TargetChecks.Answer {
            switch self {
            case .slow: .unknown
            // Then the pointer is over the control, and some controls change their size under it.
            case .moved, .larger: moment == .beforeThePress ? .isThere : .hasChanged
            // On its way, the pointer clicks nothing. So it does not matter yet what a click would reach.
            case .covered, .coveredByAnotherApp, .otherControlInIt, .nothingAtItsPoint:
                moment == .beforeTheMove ? .isThere : .hasChanged
            default: .hasChanged
            }
        }
    }

    @Test("If anything about the control or its window has changed, the pointer does nothing",
          arguments: Change.allCases, moments)
    private func controlHasChanged(_ change: Change, moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(1), text = app.add(kAXStaticTextRole, in: 2)
        let checks = try await checks(in: app)
        #expect(checks.look(moment) == .isThere)
        switch change {
        case .role: app.elements[2]?.role = kAXPopUpButtonRole
        case .subrole: app.elements[2]?.subrole = kAXCloseButtonSubrole
        case .disabled: app.elements[2]?.isEnabled = false
        case .enabledIsUnknown: app.elements[2]?.isEnabled = nil
        case .moved: app.move(2, by: 1)
        case .movedAway: app.move(2, by: 40)
        case .larger: app.elements[2]?.frame = DesktopRect(x: 120, y: 120, width: 31, height: 30)
        case .hasNoFrame: app.elements[2]?.frame = nil
        case .gone: app.elements[2] = nil
        case .slow: app.onMessage = { if $1.element == 2 { $0.clock.advance(by: $1.timeout) } }
        case .covered: app.add(kAXGroupRole)
        case .coveredByAnotherApp: app.addNotification(quickScope)
        case .otherControlInIt: app.elements[text]?.role = kAXCheckBoxRole
        case .nothingAtItsPoint: app.layers = []
        case .otherWindowInFront: app.addWindow()
        case .noWindowInFront: app.focusedWindow = nil
        case .otherAppInFront: app.isInFront = false
        case .menuOpened: app.addMenu(DesktopRect(x: 500, y: 500, width: 100, height: 100))
        case .windowMoved: app.move(1, by: 1)
        }
        #expect(checks.look(moment) == change.answer(at: moment))
        #expect(checks.isCurrent() == (change.answer(at: moment) == .isThere))
    }

    /// No search finds a control of another app. If one did, there would still be no click.
    @Test("A control of another app gets no click. A part of the window that belongs to a service of macOS does",
          arguments: [true, false])
    func controlOfAnotherApp(liesInTheWindow: Bool) throws {
        let app = FakeTargetApp.withButtons(1), place = DesktopRect(x: 500, y: 500, width: 100, height: 20)
        let button = app.add(kAXButtonRole, place, in: liesInTheWindow ? 1 : app.addNotification(place))
        app.elements[button]?.process = FakeTargetApp.otherProcess
        var found = try app.labels()
        #expect((found.control(button) != nil) == liesInTheWindow)
        let questions = app.questions(), element = FakeTargetApp.token(button)
        let facts = try #require(questions.ask(element, app.facts))
        let control = FoundControl(
            element, facts, .button, in: found.window, for: .labels(display: quickScope, area: quickScope), questions)
        found.controls = [try #require(control)]
        for moment in Self.moments {
            #expect(app.look(at: button, in: found, moment) == (liesInTheWindow ? .isThere : .hasChanged))
        }
    }

    /// The person has seen one point, and nothing else may be clicked.
    @Test("If something covers the shown point, there is no click, also if another part of the control is free")
    func shownPoint() async throws {
        let app = FakeTargetApp.withButtons(0), button = app.add(kAXButtonRole, Self.place)
        let checks = try await checks(in: app)
        app.add(kAXGroupRole, DesktopRect(x: 390, y: 300, width: 20, height: 20))
        #expect(checks.look(.beforeThePress) == .hasChanged)
        #expect(try app.labels().point(of: button) == DesktopPoint(x: 308, y: 315), "a new search finds the free part")
    }

    /// In Free Mode, the pointer can be a little beside the point that the search has found.
    @Test("Before the press, Arpino asks about the place where the button goes down", arguments: [
        (400, .isThere), (401, .hasChanged), (403, .hasChanged), (404, .isThere),
        // Beside the control there is only the window.
        (499, .isThere), (501, .hasChanged),
    ] as [(Double, TargetChecks.Answer)])
    func placeOfThePress(x: Double, answer: TargetChecks.Answer) async throws {
        let app = FakeTargetApp.withButtons(0)
        app.add(kAXButtonRole, Self.place)
        let checks = try await checks(in: app)
        app.add(kAXGroupRole, DesktopRect(x: 401, y: 300, width: 3, height: 20))
        #expect(checks.look(.beforeThePress, at: DesktopPoint(x: x, y: 310)) == answer)
    }

    /// Some apps name the control for every point near it.
    @Test("The place of the press must lie in the frame that the control has then", arguments: [
        (400, .isThere), (404, .hasChanged),
    ] as [(Double, TargetChecks.Answer)])
    func smallerControl(x: Double, answer: TargetChecks.Answer) async throws {
        let app = FakeTargetApp.withButtons(0), button = app.add(kAXButtonRole, Self.place)
        let checks = try await checks(in: app)
        app.elements[button]?.frame = DesktopRect(x: 300, y: 300, width: 102, height: 20)
        app.alwaysNamed = button
        #expect(checks.look(.beforeThePress, at: DesktopPoint(x: x, y: 310)) == answer)
    }

    /// For example "Following", which says "Unfollow" as soon as the pointer is there.
    @Test("A button can show another word under the pointer. So its name counts only until the pointer is there",
          arguments: moments)
    private func otherName(moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(1)
        app.elements[2]?.title = "Following"
        let checks = try await checks(in: app)
        #expect(checks.look(moment) == .isThere)
        app.elements[2]?.title = "Unfollow"
        #expect(checks.look(moment) == (moment == .beforeThePress ? .isThere : .hasChanged))
    }

    /// What tells that a cell or a group takes a click.
    enum Sign: CaseIterable {
        case canBePressed, canBeSelected, isInCollection
        /// These count in a page.
        case canHaveKeyboard, hasStyle

        var isInPage: Bool { [.canHaveKeyboard, .hasStyle].contains(self) }

        func set(_ isThere: Bool, of item: Int, in app: FakeTargetApp) {
            switch self {
            case .canBePressed: app.elements[item]?.reactsToClick = isThere
            case .canBeSelected: app.elements[item]?.settable = isThere ? [kAXSelectedAttribute] : []
            case .canHaveKeyboard: app.elements[item]?.settable = isThere ? [kAXFocusedAttribute] : []
            case .hasStyle: app.elements[item]?.styles = isThere ? ["clickable-icon"] : []
            case .isInCollection: app.elements[item - 1]?.subrole = isThere ? "AXSectionList" : nil
            }
        }
    }

    @Test("A row that has moved out of its collection gets no click", arguments: moments)
    private func movedRow(moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(0), collection = app.add(kAXListRole, subrole: "AXSectionList")
        let row = app.add(kAXRowRole, Self.place, in: collection), checks = try await checks(in: app)
        #expect(checks.look(moment) == .isThere)
        let other = app.add()
        app.elements[row]?.parent = other
        #expect(checks.look(moment) == .hasChanged)
    }

    /// macOS calls all entries of a collection disabled. In every other place, that is true.
    @Test("A disabled entry gets a click only as long as it lies in a collection",
          arguments: [kAXButtonRole, kAXCheckBoxRole, kAXRowRole], moments)
    private func disabledEntry(role: String, moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(0), collection = app.add(kAXListRole, subrole: "AXSectionList")
        let entry = app.add(role, Self.place, in: collection, reactsToClick: true)
        app.elements[entry]?.isEnabled = false
        let checks = try await checks(in: app)
        #expect(checks.look(moment) == .isThere)
        // A group can lie between a collection and its rows. But another control in an entry tells the truth.
        let group = app.add(kAXGroupRole, Self.place, in: collection)
        app.elements[collection]?.children = [group]
        app.elements[group]?.children = [entry]
        app.elements[entry]?.parent = group
        #expect(checks.look(moment) == (role == kAXRowRole ? .isThere : .hasChanged))
        app.elements[entry]?.parent = collection
        #expect(checks.look(moment) == .isThere)
        app.elements[collection]?.subrole = nil
        #expect(checks.look(moment) == .hasChanged)
    }

    /// SwiftUI calls every link in a text disabled.
    @Test("A disabled link gets a click only as long as it lies in a text", arguments: moments)
    private func disabledLink(moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(0), text = app.add(kAXStaticTextRole, Self.place)
        app.elements[app.add("AXLink", in: text)]?.isEnabled = false
        let checks = try await checks(in: app)
        #expect(checks.look(moment) == .isThere)
        app.elements[text]?.role = kAXGroupRole
        #expect(checks.look(moment) == .hasChanged)
    }

    @Test("A cell or a group gets a click only as long as its app says that it takes one",
          arguments: Sign.allCases, moments)
    private func item(sign: Sign, moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(0), around = app.add(sign.isInPage ? "AXWebArea" : kAXListRole)
        app.isFromChromium = sign.isInPage
        if sign.isInPage { app.pageDescription = .ofElectron }
        let item = app.add(sign == .hasStyle ? kAXGroupRole : kAXCellRole, Self.place, in: around)
        sign.set(true, of: item, in: app)
        let checks = try await checks(in: app)
        #expect(checks.look(moment) == .isThere)
        sign.set(false, of: item, in: app)
        #expect(checks.look(moment) == .hasChanged)
    }

    @Test("Some apps name another part of the same control each time. The click still reaches it")
    func otherPart() async throws {
        let app = FakeTargetApp.withButtons(1), texts = [app.add(in: 2), app.add(in: 2)]
        let checks = try await checks(in: app), count = Locked(0)
        app.onMessage = { app, message in
            guard message.question == .top else { return }
            let first = count.update { $0 += 1; return $0 % 2 }
            app.layers = [texts[first], texts[1 - first], 2, 1]
        }
        for _ in 0..<2 { #expect(checks.look(.beforeThePress) == .isThere) }
    }

    // MARK: What can happen during the look

    /// A look at a control with a name. Something happens during this message.
    private func look(
        _ moment: Moment = .beforeThePress, inChrome: Bool = false, during message: Int,
        _ change: @escaping @Sendable (FakeTargetApp) -> Void
    ) async throws -> (answer: TargetChecks.Answer, messages: Int) {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = inChrome
        app.add(kAXButtonRole, Self.place, in: inChrome ? app.add("AXWebArea") : 1, title: "Save")
        let checks = try await checks(in: app), before = app.messages.count
        app.onMessage = { app, _ in if app.messages.count == before + message { change(app) } }
        return (checks.look(moment), app.messages.count - before)
    }

    @Test("What is on top at the point is the last question. So nothing can come over the control unseen before that",
          arguments: [true, false])
    func coveredMeanwhile(byAnotherApp: Bool) async throws {
        let messages = try await look(during: 0) { _ in }.messages
        for message in 1...messages {
            let look = try await look(during: message) {
                if byAnotherApp { $0.addNotification(quickScope) } else { $0.add(kAXGroupRole) }
            }
            #expect(look.answer == .hasChanged, "message \(message)")
        }
    }

    @Test("The look has half a second. When it is over, nothing more is asked, and there is no click",
          arguments: moments)
    private func timeIsOver(moment: Moment) async throws {
        let messages = try await look(moment, during: 0) { _ in }.messages
        for message in 1...messages {
            let look = try await look(moment, during: message) { $0.clock.advance(by: ControlLook.longestLook) }
            #expect(look == (.unknown, message))
        }
    }

    @Test("Each answer can take all the time that is left, except the last one. That one would be too old then",
          arguments: moments)
    private func slowAnswer(moment: Moment) async throws {
        let messages = try await look(moment, during: 0) { _ in }.messages
        // Every message takes a millisecond of its own.
        let time = ControlLook.longestLook - UInt64(messages + 1) * FakeTargetApp.millisecond
        for message in 1...messages {
            let look = try await look(moment, during: message) { $0.clock.advance(by: time) }
            #expect(message < messages ? look == (.isThere, messages) : look.answer == .unknown)
        }
    }

    @Test("If the app is busy for a moment during the last answer, it is asked everything again", arguments: moments)
    private func slowLastAnswer(moment: Moment) async throws {
        let messages = try await look(moment, during: 0) { _ in }.messages
        let look = try await look(moment, during: messages) {
            $0.clock.advance(by: 200 * FakeTargetApp.millisecond)
        }
        #expect(look == (.isThere, 2 * messages))
    }

    /// Before the press, a late answer of the page could look like one to the next questions. But before the move,
    /// nobody asks the page what is on top.
    @Test("In a page of Chrome, that is so only before the pointer moves", arguments: moments)
    private func slowLastAnswerInChrome(moment: Moment) async throws {
        let messages = try await look(moment, inChrome: true, during: 0) { _ in }.messages
        let look = try await look(moment, inChrome: true, during: messages) {
            $0.clock.advance(by: 200 * FakeTargetApp.millisecond)
        }
        #expect(look == (moment == .beforeTheMove ? (.isThere, 2 * messages) : (.unknown, messages)))
    }

    @Test("Each look asks where the windows of Arpino are. If the main thread is too busy for that, there is no click",
          arguments: moments)
    private func ownWindows(moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(1), windows = Locked<[DesktopRect]?>([]), waits = Collector<UInt64>()
        let checks = try await checks(in: app, ownWindows: {
            waits.append($0)
            return windows.value
        })
        #expect(checks.look(moment) == .isThere && app.ownHitTests.isEmpty)
        #expect(waits.values.last == ControlLook.longestLook)
        windows.value = [quickScope]
        _ = checks.look(moment)
        #expect(app.ownHitTests.isEmpty == (moment == .beforeTheMove))
        windows.value = nil
        let questions = app.messages.count
        #expect(checks.look(moment) == .unknown && !checks.isCurrent())
        #expect(app.messages.count == questions)
    }

    // MARK: How long the answer counts

    @Test("The answer counts for 150 ms after the last question. Before the first look, there is none",
          arguments: moments, [0, 100])
    private func lifetime(moment: Moment, lastAnswerTakes milliseconds: UInt64) async throws {
        let app = FakeTargetApp.withButtons(1), clock = app.clock, checks = try await checks(in: app)
        #expect(!checks.isCurrent())
        let last: FakeTargetApp.Question = moment == .beforeTheMove ? .facts : .top, askedAt = Locked<UInt64>(0)
        app.onMessage = { app, message in
            guard message.question == last else { return }
            askedAt.value = clock.value
            clock.advance(by: milliseconds * FakeTargetApp.millisecond)
        }
        #expect(checks.look(moment) == .isThere)
        clock.value = askedAt.value + ControlLook.lifetime - 1
        #expect(checks.isCurrent())
        clock.advance(by: 1)
        #expect(!checks.isCurrent())
    }

    @Test("A no ends the yes of the look before it")
    func laterNo() async throws {
        let app = FakeTargetApp.withButtons(1), checks = try await checks(in: app)
        #expect(checks.look(.beforeTheMove) == .isThere && checks.isCurrent())
        app.elements[2] = nil
        #expect(checks.look(.beforeThePress) == .hasChanged && !checks.isCurrent())
    }

    enum Movement: CaseIterable { case duringTheSearch, beforeTheLook, duringTheLook, afterTheLook }

    /// An app tells the new places of its controls only a while after the event that has moved its page. And a list can
    /// use the row for something else, with the same place and the same role.
    @Test("If the page has moved since the search began, there is no click, also when it is still again",
          arguments: Movement.allCases, moments)
    private func pageMoves(_ movement: Movement, moment: Moment) async throws {
        let app = FakeTargetApp.withButtons(1), clock = app.clock, motion = PageMotion(now: { clock.value })
        let hook = Hook()
        app.onMessage = { _, _ in hook.pass() }
        if movement == .duringTheSearch { hook.once(atPass: 3) { motion.noteMove() } }
        let checks = try await checks(in: app, pageMotion: motion)
        switch movement {
        case .duringTheSearch: break
        case .beforeTheLook: motion.noteMove()
        case .duringTheLook:
            hook.once(atPass: 3) { motion.noteMove() }
            #expect(checks.look(moment) == .isThere && !checks.isCurrent())
        case .afterTheLook:
            #expect(checks.look(moment) == .isThere && checks.isCurrent())
            motion.noteMove()
            #expect(!checks.isCurrent())
        }
        let questions = app.messages.count
        for _ in 1...2 {
            #expect(checks.look(moment) == .hasChanged && app.messages.count == questions, "nobody asks the app")
            clock.advance(by: PageMotion.pause)
        }
    }
}
