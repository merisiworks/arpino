import ApplicationServices
import ArpinoCore

/// Asks the app which control gets a click at a point.
///
/// Frames do not tell it: a list scrolls under the bar at the top of a page, a dialog lies on the controls behind it,
/// and a row of a list holds buttons of its own. Only the app knows what is on top in its window.
struct ControlHitTest {
    typealias Place = AppQuestions.Place

    enum Answer {
        /// A click at this point reaches the control. There, the app names this element.
        case control(at: DesktopPoint, by: Place)
        /// Another control in it takes the click, for example the button that fills a row. Then only that one counts.
        /// It can also be disabled, and then the click does nothing.
        case inner(Place)
        /// Something else is on top. Nil if it is a window, and nobody has asked what it is.
        case other(Place?)
        /// The app says that it has nothing there.
        case nothing
        /// The app does not tell it, or the time was over before it had answered.
        case unknown

        /// What the app names, if a click reaches the control.
        var reached: Place? { if case .control(_, let place) = self { place } else { nil } }
    }

    /// How many steps up it can be from the element at a point to the control that it belongs to.
    private static let longestWayUp = 16
    /// How long a page needs for a hit test in Chromium.
    static let chromiumDelay: UInt64 = 25_000_000
    /// The time between two questions at the same point, while the page looks.
    private static let pause: UInt64 = 8_000_000
    /// macOS counts the edge of an element as a part of it, and the frames are rounded.
    private static let edge = 2.0
    /// For each checkbox, all of these get a question.
    private static let mostPartsOfALabel = 40
    /// How far the button that a page draws over a pop-up button can reach out of that one.
    private static let mostAroundAPopUpButton = 8.0

    let questions: AppQuestions
    let window: FrontWindow
    /// Whether the names of styles in web pages can tell that something is a button.
    var readsStyles = false

    /// The same hit tests, for this many nanoseconds.
    func ending(after time: UInt64) -> Self {
        Self(questions: questions.ending(by: questions.now() + time), window: window, readsStyles: readsStyles)
    }

    // MARK: At a control

    /// Whether a click reaches the control. Tries its points one after the other.
    func look(for control: FoundControl) -> Answer {
        var cover: Answer?, disabled: Answer?
        for point in control.points {
            let answer = look(for: control, at: point)
            switch answer {
            // Beside a disabled control, a click can still reach the one around it.
            case .inner(let inner) where inner.facts.isEnabled == false: disabled = answer
            case .control, .inner, .unknown: return answer
            case .other: cover = answer
            case .nothing: continue
            }
        }
        return cover ?? disabled ?? .nothing
    }

    func look(for control: FoundControl, at point: DesktopPoint) -> Answer {
        let answer = quickLook(for: control, at: point)
        // Chromium keeps a hit on the text of some controls for itself and goes on with its guess. But it tells a hit
        // beside the text. After that it names the control in its whole frame, until it finds something else on top.
        guard case .other = answer, control.hidesItsText,
              control.edges.contains(where: { names(control, at: $0) }) else { return answer }
        return quickLook(for: control, at: point)
    }

    /// The last look at a control, right before the pointer acts on it.
    ///
    /// Its last question is what is on top at the point, because that gets the click. So nothing slow lies between this
    /// answer and the click. But a page in Chromium does not tell every hit, so there, older answers count too.
    ///
    /// - Parameter known: See `ChromiumLastLook`.
    /// - Parameter isSame: Asks whether the control itself is still the same.
    /// - Returns: The time of the oldest question about what is on top. Nil if a click would not reach the control.
    func timeOfHit(
        on control: FoundControl, at point: DesktopPoint, known: [AXUIElement: ElementFacts], if isSame: () -> Bool
    ) -> UInt64? {
        if control.isInPage, control.facts.isFromChromium {
            let look = ChromiumLastLook(control: control, known: known, hitTest: self)
            guard let (top, time) = look.look(at: point), isSame(), names(top, at: point) else { return nil }
            return time
        }
        guard let top = look(for: control, at: point).reached, isSame() else { return nil }
        let time = questions.now()
        // A text names itself also where a link in it takes the click, and its words can have moved by now. And some
        // apps name another part of the same control each time.
        let isSameAnswer = top.facts.role != kAXStaticTextRole && questions.element(at: point) == top.element
        return isSameAnswer || look(for: control, at: point).reached != nil ? time : nil
    }

    /// Whether Chromium names this element at the point, mostly at once. If a page is slow, its answer about the place
    /// beside the control can come between. After that, it names the control again.
    private func names(_ top: AXUIElement, at point: DesktopPoint) -> Bool {
        let end = questions.now() + 4 * Self.chromiumDelay
        while questions.element(at: point) != top {
            guard questions.isRunning, questions.now() < end else { return false }
            questions.pause(Self.pause)
        }
        return true
    }

    func quickLook(for control: FoundControl, at point: DesktopPoint) -> Answer {
        if let top = top(at: point, on: control) { return answer(for: control, at: point, top) }
        // An item is a control only if a click on it does something. In Reminders, the row above the lists can be
        // selected, but the app has nothing there that takes a click.
        return control.kind == .selectableItem && questions.hasNothing(at: point) ? .nothing : .unknown
    }

    /// What it means for the control that this element is on top at the point.
    func answer(for control: FoundControl, at point: DesktopPoint, _ top: Place) -> Answer {
        let isReached = Answer.control(at: point, by: top)
        if !control.isInPage {
            // A text names itself also where a link in it takes the click. A page names the link.
            guard let links = links(in: top) else { return .unknown }
            if let own = links.first(where: { $0.element == control.element }) {
                // The frame of a link over two lines also holds other words, for example another link. So only its own
                // letters tell where it is. And they can have moved.
                guard let part = questions.certainPart(ofLink: own.frame, in: top.element) else { return .unknown }
                return part.contains(point) ? isReached : .other(top)
            }
            if links.contains(where: { $0.frame.contains(point) }) { return .other(top) }
        }
        if standsFor(control, top) { return isReached }
        var way: [Place] = []
        for place in wayUp(from: top) {
            if place.element != control.element { way.append(place) }
            guard place.element == control.element || place.facts.parent == control.element else { continue }
            for inner in way {
                guard let takesClick = takesClick(inner, from: control) else { return .unknown }
                if takesClick { return .inner(inner) }
            }
            return isReached
        }
        let isThrough = goesThrough(top, way, to: control)
        guard questions.isRunning else { return .unknown }
        return isThrough ? isReached : .other(top)
    }

    /// Whether Chromium names something else than the control, although a click reaches the control.
    ///
    /// - Parameter way: The elements around the one that it names.
    private func goesThrough(_ top: Place, _ way: [Place], to control: FoundControl) -> Bool {
        guard control.facts.isFromChromium, way.allSatisfy({ takesClick($0, from: control) == false })
        else { return false }
        // Chrome has empty layers over its tabs, and they do not matter. But a bubble covers what is there, and so does
        // the list under its address field, which is a page.
        guard control.isInPage else { return isInWindowItself(top) }
        // The editor of VS Code shows its text over the field that takes the keys.
        let editor = control.kind == .textField ? way.first { $0.facts.subrole == "AXCodeStyleGroup" } : nil
        return questions.wayUp(from: control.element, control.facts).contains {
            $0.element == editor?.element || $0.element == top.element && isPlayer(top)
        }
    }

    /// Whether this is a player for videos or sounds. Chromium draws its buttons itself, and names the player at each
    /// of them.
    ///
    /// It looks like any other group. But the keyboard can reach it, and right in it there is a slider for the time,
    /// without a style from the page. Everything else that Chromium names around a control lies on top of it, for
    /// example the shadow behind a dialog that a page keeps out of its tree.
    func isPlayer(_ place: Place) -> Bool {
        let reads = questions.reads
        guard place.facts.role == kAXGroupRole, place.facts.subrole == nil,
              questions.ask(place.element, { reads.canSet(kAXFocusedAttribute, of: $0) }) == true,
              let parts = questions.children(of: place.element, place.facts.role) else { return false }
        return parts.prefix(12).contains {
            questions.ask($0, reads.facts)?.role == kAXSliderRole && questions.ask($0, reads.styles)?.isEmpty == true
        }
    }

    /// Whether this is a list box that Chromium draws itself, around an option of it. Chromium names the option only
    /// at its text, and the whole list box at all other places in it.
    ///
    /// If a page describes a list box of its own, Chromium names each option in its whole frame. Such a page rarely
    /// lets the keyboard reach the list and also its options, and rarely handles the clicks at the list itself.
    func isListBox(_ place: Place, around control: FoundControl) -> Bool {
        let reads = questions.reads
        return place.facts.role == kAXListRole && control.facts.role == kAXStaticTextRole
            && [place.element, control.element].allSatisfy { element in
                questions.ask(element) { reads.canSet(kAXFocusedAttribute, of: $0) } == true
            }
            && questions.ask(place.element, reads.actions)?.contains(kAXPressAction) == true
    }

    /// Whether a click on this element is none on the control around it. Nil if the app does not say it.
    private func takesClick(_ place: Place, from control: FoundControl) -> Bool? {
        switch TargetControlRole(accessibilityRole: place.facts.role) {
        // The name of an item belongs to it, also if it is a field.
        case .textField: control.kind != .selectableItem || control.isInPage
        case .some: true
        case nil: control.isInPage
            ? questions.takesClickInPage(place.element, place.facts, readsStyles: readsStyles) : false
        }
    }

    /// Whether this is the control or something in it.
    func isPart(_ place: Place, of control: AXUIElement) -> Bool {
        wayUp(from: place).contains { $0.element == control }
    }

    /// Whether the app names the control or something in it.
    func names(_ control: FoundControl, at point: DesktopPoint) -> Bool {
        top(at: point).map { isPart($0, of: control.element) } == true
    }

    /// Whether nothing covers this place of the control.
    func shows(_ control: FoundControl, at point: DesktopPoint) -> Bool {
        guard let top = top(at: point, on: control) else { return false }
        // At a link in a text, the app names only the text.
        let isItsText = top.facts.role == kAXStaticTextRole && top.element == control.facts.parent
        return isItsText || standsFor(control, top)
            || wayUp(from: top).contains { $0.element == control.element || $0.element == control.item }
    }

    /// Whether the element belongs to the app of the window, and not to a notification or another app over it.
    func isInApp(_ element: AXUIElement) -> Bool { questions.reads.process(of: element) == window.process }

    /// Some apps do not answer with the control, although a click reaches it.
    private func standsFor(_ control: FoundControl, _ top: Place) -> Bool {
        let isAround = top.element == control.facts.parent
        // Two elements of different apps can both leave open what is around them.
        let isBeside = control.facts.parent != nil && top.facts.parent == control.facts.parent
        switch top.facts.role {
        // At each part of a date, Chrome answers with the whole field. At an option of a list box, it can do the same.
        case _ where top.facts.isDate, kAXListRole:
            return wayUp(from: (control.element, control.facts)).contains { $0.element == top.element }
                && (top.facts.isDate || isListBox(top, around: control))
        // The box of many checkboxes in web pages is only a picture in their label. A click on the label counts.
        case _ where control.canHaveLabel:
            return isAround && canBeLabel(top, of: control)
                || isBeside && top.facts.role == kAXStaticTextRole
        case kAXGroupRole where (isAround || isBeside) && canBeDrawnOver(control, by: top): return true
        // Safari shows the address as a text over its field.
        case kAXStaticTextRole where control.kind == .textField: return isBeside
        // At a search field, AppKit answers with the element around it, and Spotlight with the editor over its field.
        default:
            return control.facts.subrole == kAXSearchFieldSubrole
                && (isAround || isBeside && top.facts.role == kAXTextAreaRole)
        }
    }

    /// Whether this can be the label around a checkbox. In a page, a label is a plain group with one checkbox and a few
    /// words. A toolbar, a set of choices or the page itself is none. If one of these is named at the checkbox,
    /// something lies over the checkbox.
    private func canBeLabel(_ around: Place, of control: FoundControl) -> Bool {
        guard control.isInPage else { return around.facts.role != kAXTabGroupRole }
        // Firefox gives a plain group this subrole.
        guard around.facts.role == kAXGroupRole, [nil, kAXUnknownSubrole].contains(around.facts.subrole),
              let parts = questions.children(of: around.element, around.facts.role),
              parts.count <= Self.mostPartsOfALabel else { return false }
        return parts.allSatisfy { part in
            part == control.element || questions.ask(part, questions.reads.facts).map {
                ![kAXCheckBoxRole, kAXRadioButtonRole].contains($0.role)
            } == true
        }
    }

    /// Whether this can be a button that the page has drawn over the pop-up button. The sort order of Amazon is an
    /// example.
    ///
    /// A page keeps such a button out of its tree, so the browser names the group around both. In Safari that is often
    /// a form, because the smaller groups in it are not in the tree. But after a click the button has the keyboard, and
    /// then Safari and Chrome name the button itself. Nothing else is in the group around both, and what is named
    /// covers the pop-up button and is hardly larger.
    private func canBeDrawnOver(_ control: FoundControl, by top: Place) -> Bool {
        // If a page calls its pop-up button a combo box, Firefox does so too.
        guard control.isInPage, control.kind == .popUpButton || control.facts.role == kAXComboBoxRole,
              let own = control.facts.frame, let frame = top.facts.frame,
              [own.x - frame.x, own.y - frame.y, frame.maxX - own.maxX, frame.maxY - own.maxY].allSatisfy({
                  (-Self.edge...Self.mostAroundAPopUpButton).contains($0)
              }),
              let around = wayUp(from: (control.element, control.facts)).first(where: {
                  $0.element == control.facts.parent
              }), around.facts.role == kAXGroupRole else { return false }
        return questions.children(of: around.element, around.facts.role)?.filter { $0 != top.element }
            == [control.element]
    }

    // MARK: At a point

    /// The control of this window that gets a click at the point. It can be disabled. Nil also if only a walk through
    /// the window can tell it.
    func control(at point: DesktopPoint) -> Place? {
        guard let top = top(at: point), questions.isIn(window, top.element, top.facts), !isElsewhere(top, than: point),
              // A link in the text can be meant.
              links(in: top)?.isEmpty == true else { return nil }
        var field: Place?, row: Place?
        for place in wayUp(from: top) {
            switch TargetControlRole(accessibilityRole: place.facts.role) {
            case .textField: field = field ?? place
            case .some: return field ?? place
            case nil where ItemRole(place.facts) == .row && place.facts.isEnabled != false
                && questions.reactsToClick(place.element) == true: row = place
            case nil: break
            }
        }
        guard let row else { return field }
        // Whether a field is the name of the row depends on the other fields in it.
        return field == nil ? row : nil
    }

    /// The links in a text. The app names only the text at their places. Nil if it does not tell what is in the text,
    /// or where a link in it is.
    private func links(in text: Place) -> [(element: AXUIElement, frame: DesktopRect)]? {
        guard text.facts.role == kAXStaticTextRole else { return [] }
        guard let parts = questions.ask(text.element, questions.reads.children) else { return nil }
        var links: [(AXUIElement, DesktopRect)] = []
        for part in parts {
            guard let facts = questions.ask(part, questions.reads.facts) else { return nil }
            guard facts.controlRole == .link else { continue }
            guard facts.isPlaceKnown else { return nil }
            if let frame = facts.frame { links.append((part, frame)) }
        }
        return links
    }

    /// What is on top at this point of the control.
    private func top(at point: DesktopPoint, on control: FoundControl) -> Place? {
        guard let top = top(at: point) else { return nil }
        // Then only the frames can tell what is there.
        return isElsewhere(top, than: point) && isClear(control, at: point, although: top)
            ? (control.element, control.facts) : top
    }

    /// Whether the app has named something in this window that does not even lie at the point.
    ///
    /// After a step of the mouse wheel, Safari can name its first tab everywhere in its tab bar. And at the button
    /// below a scrolling area, some windows name that area. In a page this is no mistake: there, an element can have
    /// parts outside of its frame.
    private func isElsewhere(_ place: Place, than point: DesktopPoint) -> Bool {
        guard let frame = place.facts.frame, point.distance(to: frame) > Self.edge else { return false }
        return isInWindowItself(place)
    }

    /// Whether it belongs to the window, but not to a page in it or to something in a window of its own.
    private func isInWindowItself(_ place: Place) -> Bool {
        questions.wayUp(from: place.element, place.facts).first {
            $0.element == window.element || $0.facts.isWindow || $0.facts.isPage
        }?.element == window.element
    }

    /// Whether the frames say that nothing covers this point of the control, although the app has named something else
    /// there.
    ///
    /// The app has looked into everything that is around both of them. So of the parts beside that, only the later ones
    /// can lie over it. Deeper in the window, the order tells nothing. Every part must have a frame that does not hold
    /// the point.
    private func isClear(_ control: FoundControl, at point: DesktopPoint, although top: Place) -> Bool {
        let aroundTop = questions.wayUp(from: top.element, top.facts).map(\.element)
        var inner = control.element
        for outer in questions.wayUp(from: control.element, control.facts).dropFirst() {
            guard let parts = questions.children(of: outer.element, outer.facts.role),
                  let place = parts.firstIndex(of: inner) else { return false }
            for part in aroundTop.contains(inner) ? parts[(place + 1)...] : parts[...] where part != inner {
                guard let frame = questions.ask(part, questions.reads.facts)?.frame, !frame.contains(point)
                else { return false }
            }
            if outer.element == window.element { return true }
            inner = outer.element
        }
        return false
    }

    /// What is on top at the point, for example the text in a button.
    private func top(at point: DesktopPoint) -> Place? {
        guard let first = firstAnswer(at: point) else { return nil }
        // A window of another app covers the point, whatever is in that window.
        guard first.facts.isFromChromium, isInApp(first.element) else { return first }
        // Chromium answers at once, often with a guess, and lets the page look meanwhile. The same question gets the
        // true answer a moment later.
        let end = questions.now() + Self.chromiumDelay
        var last = first
        while last.element == first.element {
            let now = questions.now()
            guard now < end else { break }
            questions.pause(min(Self.pause, end - now))
            guard let next = firstAnswer(at: point) else { return nil }
            last = next
        }
        return last
    }

    /// What the app names at once.
    func firstAnswer(at point: DesktopPoint) -> Place? {
        questions.element(at: point).flatMap { element in
            questions.ask(element, questions.reads.facts).map { (element, $0) }
        }
    }

    /// The element and what is around it in its window. A popover hangs at the button that opens it, but a click in it
    /// is none on this button.
    private func wayUp(from place: Place) -> some Sequence<Place> {
        questions.wayUp(from: place.element, place.facts).prefix(Self.longestWayUp).lazy.prefix { !$0.facts.isWindow }
    }
}
