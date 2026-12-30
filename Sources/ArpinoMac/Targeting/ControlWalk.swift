import ApplicationServices
import ArpinoCore

/// Goes through the elements of a window, from the window down, and collects the controls.
///
/// A web page can have a hundred thousand elements, and a table can have twenty thousand rows. So a page and a table
/// are asked only for the part that is in view. The only limits are the time and 5,000 elements in view of a page. If
/// one of them is reached, or if an element gives no answer, the walk is not complete, but the controls that it has
/// found still count.
struct ControlWalk {
    private static let titleBarButtons = [
        kAXCloseButtonSubrole, kAXMinimizeButtonSubrole, kAXZoomButtonSubrole, kAXFullScreenButtonSubrole,
    ]
    /// How long the walk waits for the page of an empty web view, in steps.
    private static let pageStep: UInt64 = 20_000_000
    private static let pageSteps = 10

    /// An element that the walk has not visited yet.
    private struct Stop {
        let element: AXUIElement
        let place: Place
    }

    /// Where an element lies, as far as this tells whether it is a control of its own.
    private struct Place {
        /// The element around it. Nil where the walk begins.
        var parent: ElementFacts?
        /// What gets the click on a text or a picture in it.
        var owner: Owner?
        /// Whether there is nothing else in the owner.
        var isAlone = false
        /// Whether the element is an entry of a list.
        var isInList = false
        /// Whether it is an entry of a collection, also with groups around it.
        var isInCollection = false
        /// In an app that was made for the iPad, every text and every picture says that it can be pressed.
        var isInIPadApp = false
    }

    private enum Owner {
        case control
        case item(AXUIElement)
    }

    private let questions: AppQuestions
    private let goal: SearchGoal
    private let window: FrontWindow
    private let readsStyles: Bool

    private var seen: Set<AXUIElement> = []
    private var waiting: ArraySlice<Stop> = []
    private var pages: [AXUIElement] = []
    /// The elements that gave no answer in time.
    private var slow: [Stop] = []
    /// The text fields in each item, and those of them that the search looks for.
    private var fields: [AXUIElement: (count: Int, found: [FoundControl])] = [:]

    private(set) var controls: [FoundControl] = []
    /// See `FoundControls`.
    private(set) var pageContent: [AXUIElement: ElementFacts] = [:]
    private(set) var isComplete = true
    /// Whether the window has a web page with something in it.
    private(set) var hasPage = false
    private(set) var hasOpenMenu = false
    /// Whether it has a control somewhere, besides the buttons in the title bar.
    private(set) var hasControl = false
    /// Whether it is a normal window, and not for example a bubble with a question.
    private(set) var isStandardWindow = false
    private(set) var isFromChromium = false

    /// - Parameter readsStyles: Whether the names of styles in web pages can tell that something is a button.
    init(through window: FrontWindow, for goal: SearchGoal, readsStyles: Bool, _ questions: AppQuestions) {
        self.questions = questions
        self.goal = goal
        self.window = window
        self.readsStyles = readsStyles
        add([window.element], in: Place())
        walk()
        // A field in an item is mostly its name. The first click on it selects the item, so the item counts and the
        // field does not. But a table can have a field in each of its columns. Then the fields count.
        for (item, fields) in fields where fields.count > 1 {
            controls.removeAll { $0.element == item }
            controls += fields.found
        }
    }

    /// The pages and the slow elements come last. So they take no time from the rest of the window, and each of them
    /// can have all the time that is left. An app often needs long for its first answer and is quick after it.
    private mutating func walk() {
        while questions.isRunning {
            if let stop = waiting.popFirst() {
                if !visit(stop) { slow.append(stop) }
            } else if let page = pages.popLast() {
                read(page)
            } else if let stop = slow.popLast() {
                if !visit(stop, waiting: .max) { isComplete = false }
            } else {
                return
            }
        }
        isComplete = false
    }

    /// Without a list of the elements that it knows, a circle in the tree would never end.
    private mutating func add(_ elements: [AXUIElement], in place: Place) {
        waiting += elements.filter { seen.insert($0).inserted }.map { Stop(element: $0, place: place) }
    }

    /// False if the app gave no answer in time.
    private mutating func visit(_ stop: Stop, waiting time: UInt64? = nil) -> Bool {
        let element = stop.element
        guard let facts = questions.ask(element, waiting: time, questions.reads.facts),
              let inner = elements(in: element, facts, waiting: time) else { return false }
        if element == window.element {
            isStandardWindow = facts.subrole == kAXStandardWindowSubrole
            // While a menu is open, only its items take clicks.
            if facts.isWindow { addUnlistedParts() }
        }
        isFromChromium = isFromChromium || facts.isFromChromium
        hasControl = hasControl || facts.control != nil && !Self.titleBarButtons.contains(facts.subrole ?? "")
        if facts.role == kAXMenuRole, facts.frame != nil {
            hasOpenMenu = true
            // In the menu that Chrome draws itself, some items are only a row of others.
            controls.removeAll { $0.element == facts.parent }
        }
        var place = stop.place
        if let owner = keep(element, facts, in: place) {
            place.owner = owner
            place.isAlone = true
        }
        guard !inner.isEmpty else { return true }
        place.parent = facts
        // Beside a link in a text, there are the other words.
        place.isAlone = place.isAlone && inner.count == 1 && facts.role != kAXStaticTextRole
        place.isInIPadApp = place.isInIPadApp || facts.subrole == "iOSContentGroup"
        place.isInList = isList(element, facts, in: place)
        place.isInCollection = facts.isCollection || place.isInCollection && facts.role == kAXGroupRole
        // The entries of a list in an item are items of their own.
        if place.isInList { place.owner = nil }
        add(inner, in: place)
        return true
    }

    /// What belongs to the window although some apps do not list it there. They draw their own title bar, or they do
    /// not name a popover that has no keyboard.
    private mutating func addUnlistedParts() {
        let buttons = questions.ask(window.element, questions.reads.titleBarButtons)
        let popovers = questions.popovers(over: window, in: goal.area)
        if buttons == nil || !popovers.isComplete { isComplete = false }
        add((buttons ?? []) + popovers.found, in: Place())
    }

    private func isUsable(_ facts: ElementFacts, in place: Place) -> Bool {
        facts.isUsable(in: place.parent, isInCollection: place.isInCollection)
    }

    private mutating func elements(
        in element: AXUIElement, _ facts: ElementFacts, waiting time: UInt64?
    ) -> [AXUIElement]? {
        if facts.isPage {
            pages.append(element)
            return []
        }
        switch facts.role {
        // Nothing in them is a control of its own.
        case kAXCheckBoxRole, kAXImageRole, kAXScrollBarRole, kAXSliderRole: return []
        // In other apps, a button can hold more buttons.
        case kAXButtonRole where facts.isFromChromium: return []
        // This is a closed menu. An open one is the front window itself.
        case kAXMenuRole where facts.frame == nil: return []
        default: break
        }
        if facts.subrole == kAXSearchFieldSubrole { skipMagnifier(of: element) }
        let children = questions.children(of: element, facts.role, waiting: time)
        guard children?.isEmpty == true, facts.role == kAXGroupRole else { return children }
        return questions.ask(element, waiting: time, questions.reads.isWebView).map { $0 ? page(in: element) : [] }
    }

    /// A click on the magnifier only leads into the field, except if the magnifier has a menu.
    private mutating func skipMagnifier(of field: AXUIElement) {
        guard let magnifier = questions.ask(field, questions.reads.searchButton),
              questions.ask(magnifier, questions.reads.actions)?.contains(kAXShowMenuAction) == false else { return }
        seen.insert(magnifier)
    }

    /// Whether the elements in this one are the entries of a list.
    private mutating func isList(_ element: AXUIElement, _ facts: ElementFacts, in place: Place) -> Bool {
        if facts.role == kAXListRole { return true }
        // An app that was made for the iPad has groups for its lists.
        guard place.isInIPadApp, facts.role == kAXGroupRole else { return false }
        return isKnown(questions.ask(element) { questions.reads.canSet(kAXSelectedChildrenAttribute, of: $0) })
    }

    /// True if the answer is there and says so.
    private mutating func isKnown(_ answer: Bool?) -> Bool {
        if answer == nil { isComplete = false }
        return answer == true
    }

    /// WebKit describes a page only after the first question about it. So the first search in a new tab of Safari finds
    /// an empty web view, and the page is there a moment later.
    private mutating func page(in view: AXUIElement) -> [AXUIElement] {
        for _ in 0..<Self.pageSteps {
            questions.pause(Self.pageStep)
            if let page = questions.ask(view, questions.reads.children), !page.isEmpty { return page }
        }
        isComplete = false
        return []
    }

    // MARK: Pages

    private mutating func read(_ page: AXUIElement) {
        let content = contentInView(of: page) ?? wholeContent(of: page)
        for (element, facts) in content where facts.isFromChromium { pageContent[element] = facts }
        let others = PageItems(of: content, in: goal.area, readsStyles: readsStyles, questions)
        var found = others.withoutDoubles(content.compactMap { element, facts in
            if let kind = facts.control { return control(element, facts, kind, in: nil) }
            return others.items[element].flatMap { control(element, facts, $0.kind, part: $0.part, in: nil) }
        })
        for index in found.indices where questions.isRunning {
            let control = found[index]
            found[index].clickBeside(
                control.hidesItsText ? others.silentControls(on: control) : [],
                disabled: others.disabledControls(in: control), for: goal)
        }
        controls += found
        if !others.isComplete { isComplete = false }
        hasPage = hasPage || !content.isEmpty || questions.ask(page, questions.reads.children)?.isEmpty == false
    }

    /// One message gets everything in view, however long the page is. Nil if there is no answer. macOS does not
    /// document this question, so an app with a page does not have to know it.
    private mutating func contentInView(of page: AXUIElement) -> [AppQuestions.Place]? {
        guard let elements = questions.ask(page, waiting: .max, questions.reads.visibleElements) else { return nil }
        if elements.count >= LiveAccessibilityReads.visibleElementLimit { isComplete = false }
        return elements.filter { seen.insert($0).inserted }.compactMap { element in
            let facts = questions.ask(element, questions.reads.facts)
            if facts == nil { isComplete = false }
            return facts.map { (element, $0) }
        }
    }

    /// The same from one element to the next. That includes everything that is not in view.
    private mutating func wholeContent(of page: AXUIElement) -> [AppQuestions.Place] {
        var content: [AppQuestions.Place] = [], next = [page]
        while let element = next.popLast() {
            guard let facts = questions.ask(element, questions.reads.facts),
                  let children = questions.children(of: element, facts.role) else {
                isComplete = false
                continue
            }
            if element != page { content.append((element, facts)) }
            next += children.reversed().filter { seen.insert($0).inserted }
        }
        return content
    }

    // MARK: Controls and items

    /// Keeps the element if it is a control that the search looks for.
    ///
    /// - Returns: What gets the clicks on the content of this element. Nil if that has not changed.
    private mutating func keep(_ element: AXUIElement, _ facts: ElementFacts, in place: Place) -> Owner? {
        guard TargetControlRole(accessibilityRole: facts.role) != nil else {
            guard isItem(element, facts, in: place) else { return nil }
            if let item = control(element, facts, .selectableItem, in: place) { controls.append(item) }
            // Without a place it gets no label, so what lies in it still needs its own.
            return facts.isPlaceKnown ? .item(element) : nil
        }
        let kind = isUsable(facts, in: place) ? facts.controlRole : nil
        var control = kind.flatMap { control(element, facts, $0, in: place) }
        if kind != nil, case .item(let item) = place.owner {
            if kind == .textField {
                // The old tables of AppKit have no cells, and they call each of their texts a field, for example in
                // Activity Monitor.
                if place.parent?.role == kAXRowRole { return nil }
                fields[item, default: (0, [])].count += 1
                if let control { fields[item]?.found.append(control) }
                return nil
            }
            if place.isAlone, let index = controls.firstIndex(where: { $0.element == item }) {
                control?.represent(controls.remove(at: index))
            }
        }
        if let control { controls.append(control) }
        // A text can hold pictures and files, and a click on one of them counts for itself.
        return kind == .textField ? nil : .control
    }

    /// Nil if the search does not look for it.
    ///
    /// - Parameter place: Nil in a page.
    private mutating func control(
        _ element: AXUIElement, _ facts: ElementFacts, _ kind: TargetControlRole, part: DesktopRect? = nil,
        in place: Place?
    ) -> FoundControl? {
        // Nobody can tell whether a control without a place is in view.
        if !facts.isPlaceKnown { isComplete = false }
        return FoundControl(
            element, facts, kind, part: part, isInPage: place == nil,
            text: place?.parent.flatMap { $0.role == kAXStaticTextRole ? $0 : nil }, in: window, for: goal, questions)
    }

    /// Whether a click on this element does something, although most elements of this kind only show something.
    private mutating func isItem(_ element: AXUIElement, _ facts: ElementFacts, in place: Place) -> Bool {
        guard place.owner == nil, let role = ItemRole(facts), isUsable(facts, in: place),
              !facts.isPlaceKnown || facts.frame?.intersection(window.frame)?.intersection(goal.area) != nil
        else { return false }
        // See `isEntryOfCollection`.
        if place.isInCollection, role == .row { return true }
        let canBeItem = switch role {
        case .row: true
        case .image: place.isInList || !place.isInIPadApp
        case .group, .text: place.isInList
        case .other: true
        }
        return canBeItem && isKnown(questions.reactsToClick(element))
    }
}
