import ApplicationServices
import ArpinoCore

// What counts as a control, and where in it a click goes.

extension TargetControlRole {
    /// Nil for everything that is not always a control, see `ItemRole`.
    ///
    /// The role alone decides. In Chrome, a button of a web page does not say that it can be pressed if the page
    /// handles the click elsewhere.
    init?(accessibilityRole role: String) {
        switch role {
        case kAXButtonRole, kAXColorWellRole: self = .button
        case kAXCheckBoxRole: self = .checkBox
        case kAXRadioButtonRole: self = .radioButton
        case "AXLink": self = .link // AppKit uses this role, but ApplicationServices has no constant for it.
        case kAXPopUpButtonRole: self = .popUpButton
        case kAXMenuButtonRole: self = .menuButton
        case kAXMenuItemRole: self = .menuItem
        case kAXDisclosureTriangleRole: self = .disclosureTriangle
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, kAXDateFieldRole, kAXTimeFieldRole, "AXDateTimeArea":
            self = .textField
        case kAXSliderRole: self = .slider
        case kAXIncrementorRole: self = .stepper
        default: return nil
        }
    }

    /// Whether Chromium does not tell a hit on its text. That is so for everything that a page describes as an option,
    /// a menu item, a tab, a checkbox or a button with a menu, if there is nothing but text in it.
    var hidesItsTextInChromium: Bool {
        switch self {
        case .button, .link, .textField, .disclosureTriangle: false
        default: true
        }
    }
}

/// Elements that are mostly only content. Such an element is an item, and a control, if a click on it does something.
/// Only the app can tell that.
enum ItemRole {
    /// A row or a cell.
    case row
    /// A group is an item only as an entry of a list. The Finder has one for each file in a column.
    case group
    case image
    case text
    /// An element without a kind. News has one for each article.
    case other

    init?(_ facts: ElementFacts) {
        switch facts.role {
        case kAXRowRole, kAXCellRole: self = .row
        case kAXGroupRole: self = .group
        case kAXImageRole: self = .image
        case kAXStaticTextRole: self = .text
        // The places on a map have a subrole.
        case "AXGenericElement" where facts.subrole == nil: self = .other
        default: return nil
        }
    }
}

extension AppQuestions {
    /// Whether the app can press, open or select the element.
    func reactsToClick(_ element: AXUIElement) -> Bool? {
        guard let actions = ask(element, reads.actions) else { return nil }
        // Only the Finder and the desktop have this action, for files.
        if actions.contains(kAXPressAction) || actions.contains("AXOpen") { return true }
        return ask(element) { reads.canSet(kAXSelectedAttribute, of: $0) }
    }

    /// A collection does not tell what a click on its entries does. But an entry that its app calls a row or a cell is
    /// there to be chosen, for example an app in the Apps view.
    func isEntryOfCollection(_ element: AXUIElement, _ facts: ElementFacts) -> Bool {
        ItemRole(facts) == .row && container(of: element, facts)?.isCollection == true
    }

    /// The first element around this one that is more than a group. Safari has a group around each row in the list
    /// under its address field.
    func container(of element: AXUIElement, _ facts: ElementFacts) -> ElementFacts? {
        wayUp(from: element, facts).dropFirst().first { $0.facts.role != kAXGroupRole }?.facts
    }

    /// Where a click certainly goes to the knob of a slider. Nil if the app does not tell where the knob is.
    func knob(of slider: AXUIElement, _ facts: ElementFacts) -> DesktopRect? {
        for part in ask(slider, reads.children) ?? [] {
            if let facts = ask(part, reads.facts), facts.role == kAXValueIndicatorRole { return facts.frame }
        }
        // Firefox and Control Center do not name the knob, but they tell how far it has gone. Chrome does not tell the
        // range of a slider. One that is higher than wide can begin at either end, and nobody tells at which.
        guard let frame = facts.frame, frame.width >= 2 * frame.height,
              let position = ask(slider, reads.position) else { return nil }
        // Nobody tells how large the knob is, so only a small part around its middle is certain.
        let halfKnob = min(8, frame.height / 2), certain = max(1, halfKnob / 2)
        // The frame of a slider in System Settings can hold its title too, above the track.
        let isInPage = wayUp(from: slider, facts).contains(where: \.facts.isPage)
        return DesktopRect(
            x: frame.x + halfKnob + position * (frame.width - 2 * halfKnob) - certain,
            y: (isInPage ? frame.center.y : frame.maxY - halfKnob) - certain, width: 2 * certain, height: 2 * certain)
    }

    /// Where there is nothing but this link of a text: its whole frame, or the first letter in its last line if it has
    /// more than one. The frame of such a link also holds other words, but its last line begins with the rest of the
    /// link.
    ///
    /// A text tells its lines too, but SwiftUI makes mistakes there in a script from right to left.
    ///
    /// - Returns: Nil if the app does not tell where the letters are.
    func certainPart(ofLink frame: DesktopRect, in text: AXUIElement) -> DesktopRect? {
        guard frame.height >= FoundControl.twoLinesInAText else { return frame }
        guard let count = ask(text, reads.letterCount) else { return nil }
        var letters = 0..<count, first: DesktopRect?
        while !letters.isEmpty {
            let middle = letters.lowerBound + letters.count / 2
            guard let letter = ask(text, { reads.letter(middle, of: $0) }) else { return nil }
            // The letters of a line can differ a little in height.
            if letter.maxY + letter.height / 2 > frame.maxY {
                first = letter
                letters = letters.lowerBound..<middle
            } else {
                letters = middle + 1..<letters.upperBound
            }
        }
        return first.map { $0.y - $0.height / 2 > frame.y ? $0 : frame }
    }

    /// What is in a link. The first three elements and the last one tell enough about a card that holds many things.
    fileprivate func content(of link: AXUIElement) -> [ElementFacts] {
        let inner = ask(link, reads.children) ?? []
        return (inner.prefix(3) + inner.dropFirst(3).suffix(1)).compactMap { ask($0, reads.facts) }
    }
}

extension ElementFacts {
    /// The empty part of a scroll bar calls itself a button.
    private static let ignoredSubroles = [kAXIncrementPageSubrole, kAXDecrementPageSubrole]

    /// Nil if this is not always a control.
    var controlRole: TargetControlRole? {
        Self.ignoredSubroles.contains(subrole ?? "") ? nil : TargetControlRole(accessibilityRole: role)
    }

    /// Nil also if it takes no click now.
    var control: TargetControlRole? { isEnabled == false ? nil : controlRole }

    /// Whether this is a whole web page.
    var isPage: Bool { role == "AXWebArea" }

    /// Whether this is a field for a date or a time.
    var isDate: Bool { [kAXDateFieldRole, kAXTimeFieldRole].contains(role) }

    /// Whether Chromium may not tell a hit on it, see `TargetControlRole.hidesItsTextInChromium`. An option of a list
    /// box calls itself a text, and there can be a text in a picture or in a bar.
    var canBeSilent: Bool {
        TargetControlRole(accessibilityRole: role)?.hidesItsTextInChromium
            ?? [kAXStaticTextRole, kAXImageRole, kAXProgressIndicatorRole, kAXLevelIndicatorRole].contains(role)
    }

    /// Whether this is a section of a collection, such as the results in Spotlight. See `isEntryOfCollection`.
    var isCollection: Bool { subrole == "AXSectionList" }

    /// Whether an element in this one takes clicks although macOS calls it disabled. That is so for all entries of a
    /// collection, for example the results in Spotlight and the buttons in a popover of Notes. It is also so for the
    /// links in a text of SwiftUI.
    private func enables(_ inner: ElementFacts) -> Bool {
        isCollection || role == kAXStaticTextRole && inner.controlRole == .link
    }

    /// Whether it takes clicks, as far as that depends on the word of macOS that it is disabled. The search and the
    /// last look have the same rule.
    ///
    /// - Parameter parent: What is right around it.
    /// - Parameter isInCollection: Whether it is an entry of a collection, also with groups in between.
    func isUsable(in parent: @autoclosure () -> ElementFacts?, isInCollection: @autoclosure () -> Bool) -> Bool {
        guard isEnabled == false else { return true }
        return switch ItemRole(self) {
        case .row: isInCollection()
        case .image: false
        // The App Store says of its groups that they are disabled, but they take clicks.
        case .group, .text, .other: true
        case nil: parent()?.enables(self) == true
        }
    }

    /// Whether this is a list in which a person chooses something. In a web page, every other list has a subrole of its
    /// own. Firefox says that it does not know one for a list box.
    var isListBox: Bool { role == kAXListRole && [nil, kAXUnknownSubrole].contains(subrole) }

    /// Whether a click on this part of a web page counts for itself, also if it is disabled. An option of a list box
    /// calls itself a text.
    ///
    /// - Parameter container: The first element around it that is more than a group.
    /// - Returns: Nil for a text if nobody knows what is around it.
    func isControlInPage(in container: @autoclosure () -> ElementFacts?) -> Bool? {
        if controlRole != nil { return true }
        return role == kAXStaticTextRole ? container()?.isListBox : false
    }
}

/// A control in the front window.
struct FoundControl {
    let element: AXUIElement
    let facts: ElementFacts
    let kind: TargetControlRole
    /// Whether it belongs to a web page, and not to the window around the page.
    let isInPage: Bool
    /// Whether a click at the best place can miss it. The frame of a link over two lines is around both, and much of it
    /// lies beside its text. That matters if nobody tells where its letters are. And a disabled control can fill it.
    private(set) var canMiss: Bool
    /// The part of the control in the window.
    private(set) var visibleFrame: DesktopRect
    /// Where a click can go, the best place first. If the app shows something else there, the next one is tried.
    private(set) var points: [DesktopPoint]
    /// Whether this is a slider, and the click goes to its knob.
    let isOnKnob: Bool
    /// The row or the cell that holds only this control. The person sees them as one.
    private(set) var item: AXUIElement?
    /// For the search by name. Nil if it has none, or if it was not read.
    var name: String?
    /// Controls around this one without a label. This one seems to take their click, but nobody has asked the app. So
    /// the search by name counts them too.
    var outer: [FoundControl] = []
    /// See `TargetCandidate`.
    var labelEnd: Double?

    /// The lowest height of two lines of small text. A link in a text has no room around it.
    static let twoLinesInAText = 20.0
    /// How far a click goes beside another control, see `clickBeside`. That is enough for everything that is small.
    private static let longestStep = 30.0

    /// Nil if the search does not look for it.
    ///
    /// - Parameter part: The part of the element that counts, if it is not the whole frame.
    /// - Parameter text: The text that it lies right in, if there is one.
    init?(
        _ element: AXUIElement, _ facts: ElementFacts, _ kind: TargetControlRole, part: DesktopRect? = nil,
        isInPage: Bool = false, text: ElementFacts? = nil, in window: FrontWindow, for goal: SearchGoal,
        _ questions: AppQuestions
    ) {
        guard let frame = part ?? facts.frame,
              let visible = frame.intersection(window.frame).flatMap(goal.visible),
              // The edge of the window can cut off a row of a list.
              visible.isLargeEnough(of: frame),
              // Chromium gives only the part of a frame that is in view, and one point of a row that is not.
              !isInPage || !facts.isFromChromium || min(visible.width, visible.height) >= 5 else { return nil }
        let knob = kind == .slider ? questions.knob(of: element, facts)?.center : nil
        let placeOfKnob = knob.flatMap(visible.wholePoint(nearest:))
        points = goal.points(in: visible, of: kind, knob: placeOfKnob)
        isOnKnob = placeOfKnob != nil && points.first == placeOfKnob
        guard !points.isEmpty else { return nil }
        if kind == .link, let text {
            // At each place in this frame, the app names only the text.
            let part = facts.parent.flatMap { questions.certainPart(ofLink: frame, in: $0) }
            canMiss = part == nil
            if let part, part != frame {
                // In an Arabic text, the box of a letter can reach far out of the text.
                let place = text.frame.flatMap(part.intersection)?.center
                guard let point = place.flatMap(visible.wholePoint(nearest:)) else { return nil }
                points = [point]
            }
        } else if kind == .link, !visible.isOneLine {
            // In Chromium, a look at each point takes long. So there, a place that is certain to be text comes first.
            let certain = facts.isFromChromium ? visible.certainPlace(on: questions.content(of: element)) : nil
            if let place = points.firstIndex(where: { $0 == certain }) { points.swapAt(0, place) }
            canMiss = points.first != certain
        } else {
            canMiss = false
        }
        self.element = element
        self.facts = facts
        self.kind = kind
        self.isInPage = isInPage
        visibleFrame = visible
    }

    /// Whether it can be a small box or circle with a label. In a page, a tab and a button that stays down have such a
    /// role too, but they hold their own names. Chromium has a subrole of its own for the button.
    var canHaveLabel: Bool {
        [.checkBox, .radioButton].contains(kind)
            && !(isInPage && ["AXTabButton", "AXToggleButton", kAXToggleSubrole].contains(facts.subrole))
    }

    /// Whether its app does not tell a hit on its text.
    var hidesItsText: Bool { isInPage && facts.isFromChromium && kind.hidesItsTextInChromium }

    /// The part of the element itself in the window.
    var ownFrame: DesktopRect? { facts.frame?.intersection(visibleFrame) }

    /// The places at its right and at its left edge, mostly beside its text.
    var edges: [DesktopPoint] { ownFrame.map { $0.pointsAtTheSides($0.center.y) } ?? [] }

    /// The upper corners, in the same order. A text that reaches an edge rarely reaches the corner too.
    var corners: [DesktopPoint] { ownFrame.map { $0.pointsAtTheSides($0.y + 2) } ?? [] }

    mutating func click(at point: DesktopPoint) { points = [point] }

    /// Moves the click to the side if another control lies at its place.
    ///
    /// Below an open menu there can be something small, for example the checkbox of a list. Chromium tells no hit on
    /// the text of an entry. So if that text hides all of the small control, nothing can show which of them is on top,
    /// see `ChromiumLastLook`. Beside the small control, that does not matter.
    ///
    /// And a click on a disabled control in this one does nothing. So it goes beside that one, also if that is far.
    ///
    /// In a slider and in a number field with arrows, each place means something else. So there the click stays.
    ///
    /// - Parameter others: See `PageItems.silentControls`.
    /// - Parameter disabled: See `PageItems.disabledControls`.
    mutating func clickBeside(_ others: [DesktopRect], disabled: [DesktopRect], for goal: SearchGoal) {
        guard ![.slider, .stepper].contains(kind), let point = points.first, let own = ownFrame else { return }
        let isOnDisabled = disabled.contains { $0.contains(point) }
        // The control itself and what lies around it are at every place.
        let others = (others + disabled).filter { $0.intersection(own) != own }
        /// Goes on to the side of each one that lies at the place, until there is none.
        func freePlace(_ side: (DesktopRect) -> Double) -> DesktopPoint? {
            var place = point
            while let other = others.first(where: { $0.contains(place) }) {
                guard let next = own.wholePoint(nearest: DesktopPoint(x: side(other), y: point.y)),
                      isOnDisabled || abs(next.x - point.x) <= Self.longestStep else { return nil }
                place = next
            }
            return goal.allows(place) ? place : nil
        }
        let places = [freePlace { $0.x - 2 }, freePlace { $0.maxX + 2 }].compactMap { $0 }
        if let place = places.min(by: { abs($0.x - point.x) < abs($1.x - point.x) }) { points[0] = place }
        points.removeAll { point in disabled.contains { $0.contains(point) } }
        guard points.isEmpty else { return }
        // Only the browser can tell whether clicks go through the disabled one.
        (points, canMiss) = ([point], true)
    }

    /// Stands for the item that holds only this control, for example for a row of System Settings. The label can then
    /// lie anywhere in the item, but the click still goes to the control.
    mutating func represent(_ item: FoundControl) {
        self.item = item.element
        visibleFrame = visibleFrame.union(item.visibleFrame)
    }
}

/// What a search looks for.
enum SearchGoal: Sendable {
    /// Quick Mode: the controls that get their click in the area. Only the part of the window on this display counts.
    case labels(display: DesktopRect, area: DesktopRect)
    /// Guided selection: the controls with a part in the area of the query.
    case suggestions(GuidedTargetQuery)

    /// Quick Mode has labels only on one display.
    func visible(_ part: DesktopRect) -> DesktopRect? {
        if case let .labels(display, _) = self { part.intersection(display) } else { part }
    }

    /// Only a point in it can be clicked.
    var area: DesktopRect {
        switch self {
        case let .labels(_, area): area
        case let .suggestions(query): query.area
        }
    }

    /// Whether the click on a control can go there. In Quick Mode, it can also lie outside of the area, see `points`.
    func allows(_ point: DesktopPoint) -> Bool {
        if case .suggestions = self { area.contains(point) } else { true }
    }

    /// Where a click on a control can go, the best place first. Empty if this control does not count.
    ///
    /// Often only a hit test tells which of these places gets the click. So in Quick Mode, they can also lie outside of
    /// the area. Then each label of the window belongs to the one area with its click.
    ///
    /// The best place is the middle. But the middle of a link over two lines is often beside its text, so the ends of
    /// its last line are places too. A field, a row and a slider can be as wide as the window. So in guided selection
    /// the click on one of them goes near the point that the person chose.
    ///
    /// A click on a slider sets it to that place. On its knob, a click changes nothing, and a drag begins there. So the
    /// knob comes before every other place.
    func points(in visible: DesktopRect, of kind: TargetControlRole, knob: DesktopPoint?) -> [DesktopPoint] {
        let ends = kind == .slider ? [] : visible.endsOfLastLine
        switch self {
        case .labels:
            return [knob ?? visible.wholePoint(clamping: visible.center)].compactMap { $0 } + ends
        case let .suggestions(query):
            // The first two keys choose a square. The control that the person means does not only touch its edge.
            guard let part = visible.intersection(area),
                  query.kind != .wholeCell || part.isLargeEnough(of: visible) else { return [] }
            let isWide = [.textField, .slider, .stepper, .selectableItem].contains(kind)
            let aims = isWide
                ? [knob.flatMap(part.wholePoint(nearest:)) ?? query.anchor] : [visible.center, query.anchor]
            return aims.compactMap(part.wholePoint(clamping:)) + ends.filter(area.contains)
        }
    }

    /// The order of the labels: from top to bottom, then from left to right. The controls of a grid cell have the same
    /// order. Other suggestions begin with the nearest control, and with the smallest one of several under the point.
    func ranks(_ first: FoundControl, before second: FoundControl) -> Bool {
        func rank(_ control: FoundControl) -> (Double, Double) {
            let frame = control.visibleFrame
            switch self {
            case let .suggestions(query) where query.kind != .wholeCell:
                return (query.anchor.distance(to: frame), frame.width * frame.height)
            case .labels, .suggestions: return (frame.y, frame.x)
            }
        }
        return rank(first) < rank(second)
    }
}

extension DesktopRect {
    var center: DesktopPoint { DesktopPoint(x: x + width / 2, y: y + height / 2) }

    /// Points at this height right inside of it, first at its right side and then at its left side.
    func pointsAtTheSides(_ y: Double) -> [DesktopPoint] {
        [maxX - 3, x + 3].compactMap { wholePoint(clamping: DesktopPoint(x: $0, y: y)) }
    }

    /// Whether it is too low for two lines of text. A control has some room around its text.
    var isOneLine: Bool { height < 30 }

    fileprivate func union(_ other: DesktopRect) -> DesktopRect {
        let left = min(x, other.x), top = min(y, other.y)
        return DesktopRect(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
    }
}

private extension DesktopRect {
    /// Whether a person can see in this part of a control what the control is.
    func isLargeEnough(of whole: DesktopRect) -> Bool {
        width >= min(8, whole.width) && height >= min(8, whole.height)
    }

    var endsOfLastLine: [DesktopPoint] {
        [x + 8, maxX - 8].compactMap { wholePoint(clamping: DesktopPoint(x: $0, y: maxY - height / 4)) }
    }

    /// The place in the frame of a link where a click is certain to reach it: the middle if a picture, a box or a
    /// single line of text lies there, or else the beginning of the last line.
    func certainPlace(on content: [ElementFacts]) -> DesktopPoint? {
        guard let middle = wholePoint(clamping: center) else { return nil }
        let frames = content.compactMap(\.frame), whole = frames.dropFirst().reduce(frames.first) { $0?.union($1) }
        // Nothing in it means a picture without a description. A link that is higher than the one line in it is a box
        // around that line.
        let isFilled = whole?.isOneLine != false || content.contains {
            guard let frame = $0.frame, frame.contains(middle) else { return false }
            // A box has no subrole, but a piece of text in another style has one.
            return frame.isOneLine || $0.role == kAXImageRole || $0.role == kAXGroupRole && $0.subrole == nil
        }
        return isFilled ? middle : endsOfLastLine.first
    }
}

extension DesktopPoint {
    /// Zero in the rectangle.
    func distance(to rect: DesktopRect) -> Double {
        hypot(max(rect.x - x, x - rect.maxX, 0), max(rect.y - y, y - rect.maxY, 0))
    }
}
