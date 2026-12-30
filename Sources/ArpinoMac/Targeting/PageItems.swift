import ApplicationServices
import ArpinoCore

/// Finds what a person can choose in a web page, besides the controls: the options of a list box, the files in a tree
/// and the like.
///
/// Browsers say little about them. In Chrome, nothing in a page says that it can be pressed. In Firefox, every picture
/// says so if the page has a script that listens to all clicks. But the roles in a page come from its author, and an
/// option of a list box or a row of a tree is there to be chosen.
struct PageItems {
    typealias Place = AppQuestions.Place

    /// What an item is like, and the part of it that takes its click. Nil if the browser does not tell its place.
    private(set) var items: [AXUIElement: (kind: TargetControlRole, part: DesktopRect?)] = [:]
    /// False if the browser gave no answer about an element.
    private(set) var isComplete = true

    private let questions: AppQuestions
    private let facts: [AXUIElement: ElementFacts]
    /// The controls and options on whose text Chromium tells no hit.
    private var silent: [Place] = []
    private let disabled: [Place]

    /// - Parameter content: Everything in view, or everything in the page, in the order of the page.
    /// - Parameter readsStyles: Whether the names of the styles can tell that a group is a button.
    init(of content: [Place], in area: DesktopRect, readsStyles: Bool, _ questions: AppQuestions) {
        self.questions = questions
        facts = Dictionary(content.map { ($0.element, $0.facts) }, uniquingKeysWith: { first, _ in first })
        disabled = content.filter { $0.facts.controlRole != nil && $0.facts.isEnabled == false }
        for (element, facts) in content where facts.isEnabled != false {
            // The first file of a folder can lie below the area, see `cutFolders`. So the rows of a tree count
            // everywhere. They need no question. And something without a known place can lie everywhere.
            guard !facts.isPlaceKnown || facts.isRowOfTree || facts.frame?.intersection(area) != nil else { continue }
            if facts.isListBox {
                for (option, facts) in options(in: element) { items[option] = (.selectableItem, facts.frame) }
            } else if isKnown(questions.takesClickInPage(element, facts, readsStyles: readsStyles)) {
                items[element] = (facts.role == kAXGroupRole ? .button : .selectableItem, facts.frame)
            }
        }
        cutFolders()
        silent = content.filter { _, facts in
            facts.isFromChromium && facts.canBeSilent
                && facts.isControlInPage(in: wayUp(from: facts).first { $0.facts.role != kAXGroupRole }?.facts) == true
        }
    }

    /// What is around an element, from the inside to the outside, as far as it is in view. A circle in the tree would
    /// never end.
    private func wayUp(from inner: ElementFacts) -> some Sequence<Place> {
        sequence(state: inner.parent) { next -> Place? in
            guard let element = next, let facts = facts[element] else { return nil }
            next = facts.parent
            return (element, facts)
        }.prefix(100)
    }

    /// True if the answer is there and says so.
    private mutating func isKnown(_ answer: Bool?) -> Bool {
        if answer == nil { isComplete = false }
        return answer == true
    }

    /// The options can lie in groups, and the browser calls them texts.
    private mutating func options(in list: AXUIElement) -> [Place] {
        var options: [Place] = [], groups = [list], seen: Set = [list]
        while let group = groups.popLast() {
            guard let children = questions.ask(group, questions.reads.children) else {
                isComplete = false
                continue
            }
            // Without a list of the elements that it knows, a circle in the tree would never end.
            for element in children where seen.insert(element).inserted {
                guard let facts = facts[element], facts.isEnabled != false else { continue }
                switch facts.role {
                case kAXStaticTextRole: options.append((element, facts))
                case kAXGroupRole: groups.append(element)
                default: break
                }
            }
        }
        return options
    }

    /// A person sees an item and the link in it as one, and also two controls of about the same size. Then the inner
    /// one stands for both: a click on it does what the item is for, and a click beside it often does nothing.
    ///
    /// - Parameter controls: The controls of the page, in its order.
    func withoutDoubles(_ controls: [FoundControl]) -> [FoundControl] {
        let places = Dictionary(uniqueKeysWithValues: controls.indices.map { (controls[$0].element, $0) })
        var inner: [Int: [Int]] = [:]
        for (index, control) in controls.enumerated() {
            let outer = wayUp(from: control.facts).first { places[$0.element] != nil }
            // Nobody sees the choices of a closed pop-up button, so even a single one cannot stand for it. Chromium
            // before version 126 gives them the frame of the button, and later versions the top 10 pixels of it.
            if control.kind == .menuItem, outer?.facts.role == kAXPopUpButtonRole { continue }
            if let place = outer.flatMap({ places[$0.element] }) { inner[place, default: []].append(index) }
        }
        // An outer control comes before the ones in it, so the innermost of three gets the frame of the outermost.
        var controls = controls, doubles: Set<Int> = []
        for outer in controls.indices {
            guard let only = inner[outer], only.count == 1, controls[only[0]].isOne(with: controls[outer])
            else { continue }
            controls[only[0]].represent(controls[outer])
            doubles.insert(outer)
        }
        return controls.indices.filter { !doubles.contains($0) }.map { controls[$0] }
    }

    /// The frames of all controls at the place of this one on whose text Chromium tells no hit, see
    /// `FoundControl.clickBeside`. One that lies in this control gets its clicks itself, so it does not count.
    func silentControls(on control: FoundControl) -> [DesktopRect] { frames(of: silent, on: control, areInside: false) }

    /// The frames of the disabled controls in this one.
    func disabledControls(in control: FoundControl) -> [DesktopRect] {
        frames(of: disabled, on: control, areInside: true)
    }

    private func frames(of others: [Place], on control: FoundControl, areInside: Bool) -> [DesktopRect] {
        others.compactMap { other in
            guard let frame = other.facts.frame, frame.intersection(control.visibleFrame) != nil,
                  wayUp(from: other.facts).contains(where: { $0.element == control.element }) == areInside
            else { return nil }
            return frame
        }
    }

    /// In a tree, the frame of a folder can hold the rows of its files too. Then a click on its middle would hit a
    /// file, so only the part above them counts.
    private mutating func cutFolders() {
        let rows = items.filter { facts[$0.key]?.role == kAXRowRole }.compactMapValues(\.part)
        for (element, row) in rows {
            let files = rows.values.filter { row.y < $0.y && row.intersection($0) != nil }
            guard let top = files.map(\.y).min() else { continue }
            items[element]?.part = DesktopRect(x: row.x, y: row.y, width: row.width, height: top - row.y)
        }
    }
}

extension AppQuestions {
    /// Whether an element of a web page takes a click for itself, although its role does not say so. Nil if the browser
    /// gives no answer.
    ///
    /// - Parameter readsStyles: Whether the names of the styles can tell that a group is a button.
    func takesClickInPage(_ element: AXUIElement, _ facts: ElementFacts, readsStyles: Bool) -> Bool? {
        switch facts.role {
        case kAXRowRole where facts.isRowOfTree: true
        // Most tables only show something. In the others, the row or the cell can have the keyboard.
        case kAXRowRole, kAXCellRole: ask(element) { reads.canSet(kAXFocusedAttribute, of: $0) }
        case kAXGroupRole where readsStyles: ask(element, reads.styles)?.sayButton(facts)
        default: false
        }
    }
}

private extension ElementFacts {
    var isRowOfTree: Bool { role == kAXRowRole && subrole == kAXOutlineRowSubrole }
}

private extension FoundControl {
    func isOne(with outer: FoundControl) -> Bool {
        let isItem = [.selectableItem, .menuItem].contains(outer.kind) || outer.facts.subrole == "AXTabButton"
        if isItem, kind == .link { return true }
        guard let shared = visibleFrame.intersection(outer.visibleFrame) else { return false }
        return shared.width * shared.height > 0.8 * outer.visibleFrame.width * outer.visibleFrame.height
    }
}

private extension [String] {
    /// Some apps that are built on Chromium describe their buttons as groups, and then only the names of the styles
    /// tell what they are. Obsidian does so with its icons, its tabs and the files in its sidebar.
    func sayButton(_ facts: ElementFacts) -> Bool {
        map { $0.lowercased() }.contains {
            $0.contains("clickable") || $0.contains("tappable")
                // This group has no text in it. Others with such a style can be the frame around several buttons.
                || facts.subrole == "AXEmptyGroup" && $0.contains("button")
        }
    }
}
