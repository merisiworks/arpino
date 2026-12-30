import ApplicationServices
import ArpinoCore

/// Tells which controls of a page in Chromium lie under something else.
///
/// In other apps, a hit test for each control tells it. In Chromium one hit test takes 25 ms, so hundreds of links
/// would take seconds. Here the frames come first. Something in the page can only cover a control if it is around the
/// point of the control but not around the control itself, like the bar at the top of the page. Only a control in such
/// doubt gets a hit test, and a few of them tell enough about the others.
///
/// The frames in the page do not tell where a window lies over it. But a question about that is quick.
struct ChromiumCover {
    /// An element that covers this many controls covers everything in its frame that lies lower. One that only lets
    /// this many controls through covers no other.
    private static let enoughExamples = 3
    /// The time for the page, and then once more for the windows. After it, most controls that are still in doubt count
    /// as free, so that a slow browser does not lose its labels. Before a click there is one more look. The time also
    /// ends the work of Arpino itself: a page can have thousands of controls that lie on each other.
    private static let longestCheck: UInt64 = 400_000_000
    /// How many steps up this goes from an element. The memory for all ways grows with it.
    private static let longestWay = 100

    /// In the order of the page.
    private let controls: [FoundControl]
    private let elements: Set<AXUIElement>
    private let hitTest: ControlHitTest
    // The time of each begins with its first use.
    private lazy var pageTest = hitTest.ending(after: Self.longestCheck)
    private lazy var windowTest = hitTest.ending(after: Self.longestCheck)

    /// The facts about the controls and everything around them.
    private var facts: [AXUIElement: ElementFacts] = [:]
    /// Each of these elements and everything around it, from the inside to the outside.
    private var ways: [AXUIElement: [AXUIElement]] = [:]
    /// The number of the first control in each of these elements. It tells what comes earlier in the page.
    private var places: [AXUIElement: Int] = [:]
    /// The elements around a page, such as the window.
    private var outside: Set<AXUIElement> = []
    /// The controls in each control.
    private var inner: [AXUIElement: [FoundControl]] = [:]
    /// How many controls lose their click to one in them, and how many keep it. The roles of both tell which kind of
    /// example this is.
    private var examplesOfInner: [[String]: (lost: Int, kept: Int)] = [:]
    /// The elements that cover controls, and how many controls that are.
    private var covers: [AXUIElement: Int] = [:]
    /// The same, together with everything in them.
    private var boxesOfCovers: [AXUIElement: Int] = [:]
    /// The elements that do not cover a control in their frame, and how many controls that are.
    private var free: [AXUIElement: Int] = [:]
    /// The dialogs, menus and bars that lie over the page.
    private var boxes: Set<AXUIElement> = []
    /// Everything in the upper element lies over everything in the lower one.
    private var layers: [(upper: AXUIElement, lower: AXUIElement)] = []
    private(set) var covered: Set<AXUIElement> = []
    /// The covered controls that no hit test has looked at, by the one in them that seems to take their click.
    private(set) var outer: [AXUIElement: [FoundControl]] = [:]
    /// The choices of pop-up buttons. A page lists them also while the button is closed. Then nobody can see or click
    /// them. And if the page draws the open list itself, Chromium does not tell what gets a click there.
    private(set) var choices: Set<AXUIElement> = []

    init(over controls: [FoundControl], _ hitTest: ControlHitTest) {
        self.controls = controls.filter { $0.isInPage && $0.facts.isFromChromium }
        elements = Set(self.controls.map(\.element))
        self.hitTest = hitTest
        for (place, control) in self.controls.enumerated() {
            learn(control.element, control.facts, pageTest.questions)
            for element in way(to: control.element) where places[element] == nil { places[element] = place }
        }
        boxes = Set(facts.filter(\.value.isDialog).keys)
        for (page, facts) in facts where facts.isPage { outside.formUnion(way(to: page).dropFirst()) }
        for control in self.controls where control.isEverywhereInItsFrame && !isChoiceOfPopUpButton(control) {
            for outer in way(to: control.element).dropFirst() where elements.contains(outer) {
                inner[outer, default: []].append(control)
            }
        }
    }

    // MARK: What lies in the page

    /// Finds the controls under something in the page.
    mutating func findCovered() {
        var others: [FoundControl] = []
        let openChoices = openChoices()
        // What comes later in a page usually lies on top. So a menu over the bar of the page has its hit test before
        // the links under the bar can count as examples.
        for index in controls.indices.reversed() {
            let control = controls[index], isInTime = pageTest.questions.isRunning
            if isChoiceOfPopUpButton(control) {
                choices.insert(control.element)
                continue
            }
            // Such a list lies over everything else in the page.
            if openChoices.contains(where: { $0.visibleFrame.contains(control.points[0]) }) {
                covered.insert(control.element)
                continue
            }
            if let inner = innerByExamples(control) {
                outer[inner.element, default: []].append(control)
                covered.insert(control.element)
                continue
            }
            // The first one needs no question to the app.
            if isUnderKnownCover(control) || (isInTime ? isUnderAnother(index) : isUnderProbableCover(control)) {
                covered.insert(control.element)
                continue
            }
            let suspects = isInTime ? suspects(over: control) : []
            if suspects.isEmpty { others.append(control) } else { look(at: control, suspects) }
        }
        findLayer(over: others)
    }

    /// Behind a dialog there is often a dark layer over the whole page. It holds no control, so no frame tells about
    /// it. A look at one control beside the dialog finds it.
    private mutating func findLayer(over others: [FoundControl]) {
        let behind = others.filter { boxes.isDisjoint(with: way(to: $0.element)) }
        guard !boxes.isEmpty, !behind.isEmpty, let layer = look(at: behind[behind.count / 2]) else { return }
        for control in behind where frame(of: layer, contains: control.points[0]) {
            if isUnderKnownCover(control) {
                covered.insert(control.element)
            } else if !covered.contains(control.element), !isKnown(way(to: control.element), over: way(to: layer)) {
                look(at: control, [layer])
            }
        }
    }

    /// What covers the control. Nil if a click reaches it, or if another control in it takes the click.
    @discardableResult
    private mutating func look(at control: FoundControl, _ suspects: [AXUIElement] = []) -> AXUIElement? {
        let point = control.points[0], way = way(to: control.element)
        let roles = innerAtThePoint(control).map { roles(control, around: $0) }
        switch pageTest.look(for: control, at: point) {
        case .nothing, .unknown: if isUnderProbableCover(control) { covered.insert(control.element) }
        case .inner:
            covered.insert(control.element)
            if let roles { examplesOfInner[roles, default: (0, 0)].lost += 1 }
        case let .other(top?) where !way.contains(top.element):
            covered.insert(control.element)
            learn(top.element, top.facts, pageTest.questions)
            learnLayer(self.way(to: top.element), over: way, at: point)
            learnCovers(top.element, over: way)
            return top.element
        // Something around the control does not cover it. Then its point lies beside its text.
        case .control, .other:
            if let roles { examplesOfInner[roles, default: (0, 0)].kept += 1 }
            for suspect in suspects {
                free[suspect, default: 0] += 1
                learnLayer(way, over: self.way(to: suspect), at: point, canBeClear: true)
            }
        }
        return nil
    }

    /// The element covers a control. For some of the elements around it, that one example is enough.
    private mutating func learnCovers(_ element: AXUIElement, over controlWay: [AXUIElement]) {
        let parts = way(to: element).prefix { !controlWay.contains($0) }
        if let box = parts.last { boxes.insert(box) }
        for part in parts {
            boxesOfCovers[part, default: 0] += 1
            if facts[part]?.hasNoHoles == true {
                covers[part] = Self.enoughExamples
            } else if part == element {
                covers[part, default: 0] += 1
            }
        }
    }

    private func isUnderKnownCover(_ control: FoundControl) -> Bool {
        let way = way(to: control.element)
        return covers.contains { cover, examples in
            examples >= Self.enoughExamples && frame(of: cover, contains: control.points[0])
                && isKnown(self.way(to: cover), over: way)
        }
    }

    /// Without time for a look, the examples have to be enough: something that has covered every control in it so far
    /// covers this one too. But a box around the whole page can be clear except for one message in it.
    private func isUnderProbableCover(_ control: FoundControl) -> Bool {
        let way = way(to: control.element)
        guard let page = way.last(where: { facts[$0]?.isPage == true }) else { return false }
        return boxesOfCovers.contains { box, examples in
            examples >= Self.enoughExamples && free[box] == nil && frame(of: box, contains: control.points[0])
                && !way.contains(box) && !isAround(box, page)
        }
    }

    /// The elements that can cover the control, except the controls beside it.
    private func suspects(over control: FoundControl) -> [AXUIElement] {
        let way = way(to: control.element)
        return facts.compactMap { other, facts in
            guard facts.frame?.contains(control.points[0]) == true, !way.contains(other),
                  free[other, default: 0] < Self.enoughExamples else { return nil }
            let otherWay = self.way(to: other)
            // Of the elements in the control, only another control takes its click.
            if otherWay.contains(control.element) {
                return facts.control != nil || elements.contains(other) ? other : nil
            }
            // The frame of a link over two lines also holds the text beside it.
            guard !elements.contains(other), facts.role != "AXLink" else { return nil }
            return isKnown(way, over: otherWay) ? nil : other
        }
    }

    private func isChoiceOfPopUpButton(_ control: FoundControl) -> Bool { popUpButton(around: control) != nil }

    private func popUpButton(around control: FoundControl) -> AXUIElement? {
        control.kind == .menuItem ? way(to: control.element).first { facts[$0]?.role == kAXPopUpButtonRole } : nil
    }

    /// The choices that a page shows in a list of its own now. While the pop-up button is closed, they lie in it. A
    /// page can also have an invisible menu in a button, and that covers nothing.
    private func openChoices() -> [FoundControl] {
        let questions = hitTest.questions
        var isOpen: [AXUIElement: Bool] = [:]
        return controls.filter { control in
            guard let button = popUpButton(around: control),
                  facts[button]?.frame?.contains(control.visibleFrame.center) == false else { return false }
            let isKnownToBeOpen = isOpen[button] ?? (questions.ask(button, questions.reads.isExpanded) == true)
            isOpen[button] = isKnownToBeOpen
            return isKnownToBeOpen
        }
    }

    // MARK: Controls on each other

    /// The control in this one that seems to take its click, for example a link in the middle of a row.
    ///
    /// The frames tell that, except if clicks go through the inner one. So the first examples of each kind get a hit
    /// test if there is time for it. A list can have a hundred of such rows.
    private mutating func innerByExamples(_ control: FoundControl) -> FoundControl? {
        guard let inner = innerAtThePoint(control) else { return nil }
        let (lost, kept) = examplesOfInner[roles(control, around: inner)] ?? (0, 0)
        return kept == 0 && (lost >= Self.enoughExamples || !pageTest.questions.isRunning) ? inner : nil
    }

    /// The control in this one that lies at its point.
    private func innerAtThePoint(_ control: FoundControl) -> FoundControl? {
        inner[control.element]?.last { $0.visibleFrame.contains(control.points[0]) }
    }

    private func roles(_ control: FoundControl, around inner: FoundControl) -> [String] {
        [control.facts.role, inner.facts.role]
    }

    /// Whether another control beside this one lies on its point, like the options of a list that is open over the
    /// page.
    private mutating func isUnderAnother(_ index: Int) -> Bool {
        let control = controls[index], point = control.points[0], way = way(to: control.element)
        for (otherIndex, other) in controls.enumerated()
            where other.isEverywhereInItsFrame && other.visibleFrame.contains(point) {
            guard !way.contains(other.element), !self.way(to: other.element).contains(control.element) else { continue }
            let isUnder = otherIndex > index
                ? isOnTop(other, of: control, at: point) == true : isOnTop(control, of: other, at: point) == false
            if isUnder {
                learnCovers(other.element, over: way)
                return true
            }
        }
        return false
    }

    /// Whether the later one of two controls lies on the earlier one. Nil if the time was over before that was known.
    ///
    /// If Chromium does not know what is on top, it names the later one, and it can stay with that, see
    /// `FoundControl.hidesItsText`. So the later one proves nothing. But if Chromium names the earlier one, beside its
    /// text, that one is on top.
    private mutating func isOnTop(_ later: FoundControl, of earlier: FoundControl, at point: DesktopPoint) -> Bool? {
        let laterWay = way(to: later.element), earlierWay = way(to: earlier.element)
        if isKnown(laterWay, over: earlierWay) { return true }
        if isKnown(earlierWay, over: laterWay) { return false }
        guard pageTest.questions.isRunning else { return nil }
        // An edge tells something only where the later one, or a box around it, would cover it.
        let edges = parts(of: laterWay, beside: earlierWay, at: point).map { part in
            earlier.edges.filter { earlier.hidesItsText && frame(of: part, contains: $0) }
        }
        let places = edges.first { !$0.isEmpty } ?? [point]
        let isEarlierOnTop = places.contains { pageTest.names(earlier, at: $0) }
        learnLayer(isEarlierOnTop ? earlierWay : laterWay, over: isEarlierOnTop ? laterWay : earlierWay, at: point)
        return !isEarlierOnTop
    }

    // MARK: Layers

    private func isKnown(_ way: [AXUIElement], over lowerWay: [AXUIElement]) -> Bool {
        layers.contains { way.contains($0.upper) && lowerWay.contains($0.lower) }
    }

    /// One element lies on another one at this point. So do the parts of the page around them.
    ///
    /// - Parameter canBeClear: Whether the upper one perhaps only shows through the lower one.
    private mutating func learnLayer(
        _ way: [AXUIElement], over lowerWay: [AXUIElement], at point: DesktopPoint, canBeClear: Bool = false
    ) {
        guard !isKnown(way, over: lowerWay) else { return }
        let lower = parts(of: lowerWay, beside: way, at: point).last ?? lowerWay[0]
        // The whole page around a small list does not lie on top with that list.
        let upper = parts(of: way, beside: lowerWay, at: point).last { !isAround($0, lower) } ?? way[0]
        // What comes later in the page and is larger can be a clear box with a message somewhere in it.
        let comesLater = places[lower, default: .max] > places[upper, default: 0]
        if canBeClear, comesLater, isAround(lowerWay[0], upper) { return }
        layers.append((upper, lower))
    }

    /// The elements at this point that are not around both, from the inside to the outside.
    private func parts(
        of way: [AXUIElement], beside otherWay: [AXUIElement], at point: DesktopPoint
    ) -> [AXUIElement] {
        way.prefix { !otherWay.contains($0) }.filter { frame(of: $0, contains: point) }
    }

    private func frame(of element: AXUIElement, contains point: DesktopPoint) -> Bool {
        facts[element]?.frame?.contains(point) == true
    }

    /// Whether one frame holds the whole other one.
    private func isAround(_ outer: AXUIElement, _ inner: AXUIElement) -> Bool {
        guard let outer = facts[outer]?.frame, let inner = facts[inner]?.frame else { return false }
        return outer.intersection(inner) == inner
    }

    // MARK: What lies over the page

    /// Whether a window lies over this place of the control: one of another app, a bubble of the browser over its page,
    /// or the list under its address field, which is a page in a window of its own.
    ///
    /// The first answer about a page is a guess, but it is always something in the page or around it. So everything
    /// else is a window over the page.
    mutating func hasWindow(over control: FoundControl, at point: DesktopPoint) -> Bool {
        let questions = windowTest.questions
        guard let top = questions.element(at: point) else { return false }
        guard windowTest.isInApp(top) else { return true }
        guard !outside.contains(top) else { return false }
        if facts[top] == nil, let answer = questions.ask(top, questions.reads.facts) { learn(top, answer, questions) }
        if facts[control.element] == nil { learn(control.element, control.facts, questions) }
        let way = way(to: top)
        // What is in such a bubble or in that list has labels too.
        let ownWindow = window(in: self.way(to: control.element)) ?? windowTest.window.element
        if window(in: way) != nil, !way.contains(ownWindow) { return true }
        let isPage = way.contains { facts[$0]?.isPage == true }
        return control.isInPage ? !isPage && way.contains(where: outside.contains) : isPage
    }

    private func window(in way: [AXUIElement]) -> AXUIElement? { way.last { facts[$0]?.role == kAXWindowRole } }

    // MARK: The elements around a control

    private mutating func learn(_ inner: AXUIElement, _ innerFacts: ElementFacts, _ questions: AppQuestions) {
        facts[inner] = innerFacts
        var new = [inner], parent = innerFacts.parent
        while let element = parent, facts[element] == nil, new.count < Self.longestWay {
            new.append(element)
            guard let known = questions.ask(element, questions.reads.facts) else {
                parent = nil
                break
            }
            facts[element] = known
            parent = known.parent
        }
        var way = Array(parent.map(way(to:))?.prefix(Self.longestWay - new.count) ?? [])
        for element in new.reversed() {
            way.insert(element, at: 0)
            ways[element] = way
        }
    }

    private func way(to element: AXUIElement) -> [AXUIElement] { ways[element] ?? [element] }
}

private extension ElementFacts {
    var isDialog: Bool { ["AXApplicationDialog", "AXApplicationAlertDialog"].contains(subrole ?? "") }

    /// Whether it covers everything in its frame if it covers something: a dialog, a list, a menu, a page over the
    /// page, one line of text or an empty layer.
    var hasNoHoles: Bool {
        isDialog || isPage || [kAXListRole, kAXMenuRole].contains(role) || frame?.isOneLine == true
            || subrole == "AXEmptyGroup"
    }
}

private extension FoundControl {
    /// The frame of a link over two lines also holds the text beside it.
    var isEverywhereInItsFrame: Bool { kind != .link || visibleFrame.isOneLine }
}
