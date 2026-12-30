import ApplicationServices
import ArpinoCore

/// A place in a page beside a control, where the page finds something else that also lies around the control.
struct PlaceBeside {
    let point: DesktopPoint
    /// What the page should find there. That can be one of several things if they have the same size.
    let expected: Set<AXUIElement>
    /// How many things lie there that can keep the page from telling it.
    let obstacles: Int
    /// Whether it lies at an edge of the page.
    let isAtTheEdge: Bool

    /// All places that help, the best ones first.
    ///
    /// They lie at the edges of everything around the control and close to it, on the lines through its point. The ones
    /// at the edges of the page come first. In its label, the page finds the control itself, and also in an invisible
    /// part that makes a link larger, for example as large as a card. These rarely reach that far.
    ///
    /// All places lie in the page of the control. A page around that one answers earlier, so nobody could tell which of
    /// the answers is newer. And outside of all pages, the browser itself answers.
    ///
    /// - Parameter way: The control and everything around it, up to the outermost page.
    /// - Parameter known: See `FoundControls.pageContent`.
    static func all(
        around point: DesktopPoint, of control: FoundControl, in way: [AppQuestions.Place],
        known: [AXUIElement: ElementFacts], _ hitTest: ControlHitTest
    ) -> [Self] {
        let questions = hitTest.questions
        // What is in view of the page of the control.
        let area = way.filter(\.facts.isPage).compactMap(\.facts.frame).reduce(hitTest.window.frame) {
            $0?.intersection($1)
        }
        guard let page = way.firstIndex(where: \.facts.isPage), let area else { return [] }
        let outside = Set(way[page...].map(\.element)), way = way[...page]
        // Chromium names a date, a time, a list box or a player as a whole, also at a part of it. So no place in it is
        // beside the control.
        let aroundSliders = Set(known.values.filter { $0.role == kAXSliderRole }.compactMap(\.parent))
        let whole = way.first {
            $0.facts.isDate || hitTest.isListBox($0, around: control)
                || aroundSliders.contains($0.element) && hitTest.isPlayer($0)
        }?.facts.frame
        // A control can become larger under the pointer.
        let own = whole ?? questions.ask(control.element, questions.reads.facts)?.frame ?? control.facts.frame
        let elements = Set(way.map(\.element))
        // Nothing that lies around the page is found in it, and the page itself only where there is nothing else.
        let frames = known.filter { !outside.contains($0.key) }.compactMap { element, facts in
            facts.frame.map { (element: element, facts: facts, frame: $0, size: $0.width * $0.height) }
        }
        var places: [Self] = []
        for (place, isAtTheEdge) in points(around: point, way, area) where area.contains(place) {
            guard own?.contains(place) != true, !places.contains(where: { $0.point == place }) else { continue }
            let there = frames.filter { $0.frame.contains(place) }
            // After a hit on something that does not lie at the point, Chromium could only guess what is there.
            guard there.allSatisfy({ $0.frame.contains(point) }) else { continue }
            let smallest = there.map(\.size).min()
            // What is not around the control can cover it, and this place too. Then nobody could tell where the page
            // has found it. And the page can keep a hit on a menu entry for itself, also if the control lies in it.
            let obstacles = there.count { !elements.contains($0.element) || $0.facts.canBeSilent }
            places.append(Self(
                point: place,
                expected: smallest == nil ? [way[page].element]
                    : Set(there.filter { $0.size == smallest }.map(\.element)),
                obstacles: obstacles, isAtTheEdge: isAtTheEdge))
        }
        // The order of the others stays.
        return places.sorted { $0.obstacles < $1.obstacles }
    }

    /// On all four sides at the edges of the page, then of what lies in it around the control, and at last close to the
    /// control. Most labels, rows and cards are wide and low, so the places above and below come first.
    ///
    /// - Parameter way: The control and everything around it, up to its page.
    /// - Parameter area: What is in view of the page.
    private static func points(
        around point: DesktopPoint, _ way: ArraySlice<AppQuestions.Place>, _ area: DesktopRect
    ) -> [(point: DesktopPoint, isAtTheEdge: Bool)] {
        way.enumerated().reversed().flatMap { number, place -> [(point: DesktopPoint, isAtTheEdge: Bool)] in
            guard let frame = place.facts.isPage ? area : place.facts.frame else { return [] }
            // A page can have scroll bars at its right and at its lower edge.
            let inset = number == 0 ? -5.0 : 2, end = place.facts.isPage ? 20 : inset
            return [
                DesktopPoint(x: point.x, y: frame.y + inset), DesktopPoint(x: point.x, y: frame.maxY - end),
                DesktopPoint(x: frame.x + inset, y: point.y), DesktopPoint(x: frame.maxX - end, y: point.y),
            ].map { ($0, isAtTheEdge: place.facts.isPage) }
        }
    }
}
