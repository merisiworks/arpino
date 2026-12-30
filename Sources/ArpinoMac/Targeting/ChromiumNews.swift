import ApplicationServices
import ArpinoCore

/// Makes a page in Chromium look at a control again, and waits for what it finds there.
///
/// Chromium goes on naming the last hit that it knows, as long as the point lies in the frame of that one. So this asks
/// beside the control first, see `PlaceBeside`. What the page finds there is often large, for example a toolbar or the
/// page itself, and then Chromium names that at the point too. If its answer at the point changes after that, the page
/// has really looked at the control. A busy page answers late, but in the order of the questions, see
/// `ChromiumAnswers`.
struct ChromiumNews {
    /// What the page has found at the control, and when it was asked.
    typealias Hit = (place: AppQuestions.Place, time: UInt64)

    /// How long to wait for the answer about one place. If a page needs longer, that is too old for a click anyway.
    static let longestDelay = ControlLook.lifetime - ControlHitTest.chromiumDelay
    /// The time between two questions at the point.
    private static let pause: UInt64 = 8_000_000

    private let control: FoundControl
    private let point: DesktopPoint
    /// The page of the control, and the one around all others.
    let page: AXUIElement
    private let outerPage: AXUIElement
    private let known: [AXUIElement: ElementFacts]
    private let hitTest: ControlHitTest
    /// Places beside the control. If the page has told nothing at one of them, it goes to the end.
    private var places: [PlaceBeside]
    private var answers: ChromiumAnswers
    /// The other places in the control where this has asked the page.
    private var askedInTheControl: Set<DesktopPoint> = []
    /// The first question about the control that the page has not answered yet.
    private var firstQuestion: UInt64 = 0
    /// Whether Chromium still answers.
    private var isAnswering = true

    /// Nil if the control lies in no page, or if Chromium does not answer.
    ///
    /// - Parameter known: See `FoundControls.pageContent`.
    init?(
        at point: DesktopPoint, of control: FoundControl, in known: [AXUIElement: ElementFacts],
        _ hitTest: ControlHitTest
    ) {
        let wayUp = Array(hitTest.questions.wayUp(from: control.element, control.facts))
        guard let page = wayUp.first(where: \.facts.isPage), let last = wayUp.lastIndex(where: \.facts.isPage)
        else { return nil }
        let way = Array(wayUp[...last]), elements = Set(way.map(\.element))
        self.control = control
        self.point = point
        self.page = page.element
        outerPage = wayUp[last].element
        self.known = known
        self.hitTest = hitTest
        places = PlaceBeside.all(around: point, of: control, in: way, known: known, hitTest)
        answers = ChromiumAnswers(
            about: way[0], in: elements, page: page.element,
            atThePoint: elements.union(known.filter { $1.frame?.contains(point) == true }.keys))
        askAtThePoint()
        guard isAnswering else { return nil }
    }

    private var questions: AppQuestions { hitTest.questions }
    private var isRunning: Bool { isAnswering && questions.isRunning }
    /// Whether it can still turn out that the control is on top.
    var canGoOn: Bool { isRunning && (!answers.isCovered || isAtAGap) }

    /// What Chromium names at the point now.
    var last: ChromiumAnswers.Name { answers.last }

    /// Whether the page has found this at the point itself, for example the text in a cell. Then it lies at no other
    /// place in the control. And there is nothing small at these places: after a hit on that, Chromium would guess.
    var isFromThePoint: Bool {
        askedInTheControl.allSatisfy { place in
            last.place.facts.frame?.contains(place) == false && !known.values.contains {
                $0.frame?.contains(place) == true && $0.frame?.contains(point) == false
            }
        }
    }

    /// The last question at the point that even a slow page has answered by now.
    var lastAnswered: UInt64? { answers.lastAnswered(after: Self.longestDelay, at: questions.now()) }

    // MARK: Waiting

    /// Waits for what the page finds at the control.
    ///
    /// - Parameter own: Places that count like the point. The page does not tell a hit on the text of some controls.
    ///   But it tells a hit beside the text, and Chromium then names the control in its whole frame.
    /// - Returns: Nil if something else is on top, if the page tells nothing, or if the time is over.
    mutating func wait(with own: [DesktopPoint] = []) -> Hit? {
        var isSecondRound = false
        while isRunning, !answers.isCovered, let place = nextPlace {
            guard askElsewhere(at: place.point, and: own) else {
                // The page has heard nothing of that question.
                guard places.contains(where: { $0.point == place.point }) else { continue }
                if answers.canBeShown {
                    // The next answer at the same place tells more, but not if something else can be found there too.
                    if answers.canBeCovered { putLast(place.point) }
                    continue
                }
                if isSecondRound || isStuck && !own.isEmpty { return nil }
                // Often a page is busy only for a moment.
                if isStuck { isSecondRound = true } else { putLast(place.point) }
                continue
            }
            follow(until: firstQuestion + wait(for: own), while: \.answers.isOpen)
            guard let start = answers.start else {
                // What Chromium goes on naming can also be what the page has found there, for example a video around
                // its buttons. Then a place outside of that tells it.
                if isSecondRound || !own.isEmpty { return nil }
                isSecondRound = true
                continue
            }
            // Close to the control, the page can have found an invisible part of it. A text has no such parts.
            guard own.isEmpty, !place.isAtTheEdge, last.place.facts.role != kAXStaticTextRole,
                  nextPlace?.isAtTheEdge == true else { return (last.place, start) }
        }
        return nil
    }

    /// Waits until Chromium names the control at the point, if no other place can change what it names.
    ///
    /// - Returns: Whether it does. False if there is another place.
    mutating func namesTheControlWithoutOtherPlaces() -> Bool {
        guard nextPlace == nil else { return false }
        follow(until: questions.now() + Self.longestDelay) { !$0.answers.isControl($0.last) }
        return answers.isControl(last)
    }

    /// Goes on asking at the point until this time, because something else can still come.
    ///
    /// - Returns: Whether Chromium has named nothing but the control since then.
    mutating func namesOnlyTheControl(until end: UInt64) -> Bool {
        let before = answers.names.count
        func isSame(_ news: Self) -> Bool { news.answers.names[before...].allSatisfy(news.answers.isControl) }
        askAtThePoint()
        follow(until: end, while: isSame)
        return isSame(self)
    }

    /// Places on both sides of the point.
    private var sides: [DesktopPoint] { [-12, 12].map { DesktopPoint(x: point.x + $0, y: point.y) } }

    /// Whether the page names itself at the point, but the control can still be there.
    ///
    /// The page does that at a space, which is narrow. A layer that the tree does not show can also be named as the
    /// page, but it mostly covers more. It can cover all of a small control, so both places must lie in the control.
    private var isAtAGap: Bool {
        answers.isPageNamed && sides.allSatisfy { control.ownFrame?.contains($0) == true }
    }

    /// Waits until the page has found the control on both sides of the point, if that can be a space.
    ///
    /// - Returns: The time of the first question that has shown the second side.
    mutating func waitBesideTheGap() -> UInt64? {
        guard isAtAGap else { return nil }
        // The page answers the older questions at other places of the control first. These do not count here.
        if !askedInTheControl.isEmpty {
            follow(until: firstQuestion + min(3 * answers.delay, Self.longestDelay)) { _ in true }
        }
        return waitInTheControl(at: sides[0]) == nil ? nil : waitInTheControl(at: sides[1])
    }

    private mutating func waitInTheControl(at place: DesktopPoint) -> UInt64? {
        let time = questions.now()
        answers.ask(at: .own(place), time)
        guard questions.element(at: place) != nil else { return nil }
        // Otherwise the next answer about the point comes at once, and nobody sees this one.
        questions.pause(ControlHitTest.chromiumDelay)
        askAtThePoint()
        follow(until: time + Self.longestDelay, while: \.answers.isPageNamed)
        guard answers.isControl(last) else { return nil }
        // Then the page names itself again. Without that, its answer about the point could be older than that one.
        follow(until: questions.now() + Self.longestDelay) { !$0.answers.isPageNamed }
        return answers.startBesideTheGap
    }

    // MARK: Other places

    /// The best places. Something else could be on top at the worse ones, so these count only if no better one helps.
    private var best: some Collection<PlaceBeside> { places.prefix { $0.obstacles == places[0].obstacles } }

    /// Whether all best places lie in what Chromium names.
    private var isStuck: Bool { best.allSatisfy { $0.expected.contains(last.element) } }

    /// The next place where the page should find something else than what Chromium names at the point now.
    private var nextPlace: PlaceBeside? { best.first { !$0.expected.contains(last.element) } ?? places.first }

    /// The page has told nothing there, so the others come first now.
    private mutating func putLast(_ place: DesktopPoint) {
        guard let index = places.firstIndex(where: { $0.point == place }) else { return }
        places.append(places.remove(at: index))
    }

    /// Asks at another place, and then in the control, until Chromium names at the point what the page has found at the
    /// other place.
    ///
    /// - Returns: Whether that has come, or already the answer about the control.
    private mutating func askElsewhere(at place: DesktopPoint, and own: [DesktopPoint]) -> Bool {
        // If all places lie in what Chromium names, they help as soon as the page has told something about the control.
        if isStuck {
            let count = answers.names.count
            askControl(own)
            follow(until: questions.now() + wait(for: own)) { $0.answers.names.count == count }
            if answers.names.count == count { return false }
        }
        answers.beginRound()
        let end = questions.now() + Self.longestDelay
        guard askThePage(at: place) else { return false }
        // If the page looks at the control too early, its answer comes right after this one, and nobody sees this one.
        questions.pause(ControlHitTest.chromiumDelay)
        askControl(own, waitsForNews: true)
        follow(until: end) { $0.answers.isOpen && $0.answers.mark == nil }
        return answers.mark != nil || answers.start != nil
    }

    /// How long to wait for an answer about the control.
    ///
    /// The page does not tell a hit on the text of some controls. Then no answer comes, however long this waits.
    private func wait(for own: [DesktopPoint]) -> UInt64 {
        own.isEmpty || answers.delay == 0 ? Self.longestDelay : answers.delay + ControlHitTest.chromiumDelay
    }

    // MARK: Questions

    /// - Parameter waitsForNews: Whether what the page has found at another place must be seen first.
    private mutating func askControl(_ own: [DesktopPoint], waitsForNews: Bool = false) {
        firstQuestion = questions.now()
        // If the page is quick, this is the last moment to see what has come from elsewhere.
        askAtThePoint()
        if waitsForNews, !own.isEmpty, !answers.hasNews {
            // While a page loads, it can keep an answer until the next question. The questions below follow each other
            // at once, so then nobody would see it.
            questions.pause(Self.pause)
            askAtThePoint()
        }
        for place in own where isAnswering {
            askedInTheControl.insert(place)
            answers.ask(at: .own(place), questions.now())
            isAnswering = questions.element(at: place) != nil
            // If something covers only the point, that must come right after this one.
            askAtThePoint()
        }
    }

    /// Asks at another place.
    ///
    /// Something else can lie over the page there, for example a notification. And at the free places in the title bar
    /// of VS Code, one can move the window. Then the page hears nothing of the question, so this place does not help.
    private mutating func askThePage(at place: DesktopPoint) -> Bool {
        let time = questions.now()
        guard let element = questions.element(at: place) else {
            isAnswering = false
            return false
        }
        guard isInTheOuterPage(element) else {
            places.removeAll { $0.point == place }
            return false
        }
        answers.ask(at: .beside(place), time)
        return true
    }

    /// Also if it lies in a page in that one, as far as anybody knows.
    private func isInTheOuterPage(_ element: AXUIElement) -> Bool {
        if known[element] != nil || element == control.element { return true }
        guard hitTest.isInApp(element), let facts = questions.ask(element, questions.reads.facts) else { return false }
        return questions.wayUp(from: element, facts).contains { $0.element == outerPage }
    }

    /// Goes on asking at the point until this time, as long as what Chromium has named does not tell enough.
    private mutating func follow(until end: UInt64, while isOpen: (Self) -> Bool) {
        while isRunning, isOpen(self) {
            let now = questions.now()
            guard now < end else { return }
            questions.pause(min(Self.pause, end - now))
            askAtThePoint()
        }
    }

    private mutating func askAtThePoint() {
        guard isAnswering else { return }
        answers.ask(at: .point, questions.now())
        // A window of another app covers the page, whatever the page says.
        guard let place = hitTest.firstAnswer(at: point), hitTest.isInApp(place.element) else {
            isAnswering = false
            return
        }
        guard place.element != answers.names.last?.place.element else { return }
        let time = questions.now(), way = questions.wayUp(from: place.element, place.facts)
        let end = way.first { [control.element, page].contains($0.element) }?.element
        // Another control in this one can take the click, for example a button that has come up in a row.
        let isReached = hitTest.answer(for: control, at: point, place).reached != nil
        let isControl = isReached && end == control.element
        answers.add(ChromiumAnswers.Name(
            place: place, time: time, element: isControl ? control.element : place.element, isInThePage: end != nil,
            isReached: isReached))
    }
}
