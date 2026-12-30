import ApplicationServices
import ArpinoCore

/// Asks a page in Chromium what is on top of a control, so that no old answer counts.
///
/// Chromium answers at once: with the last hit that it knows, if the point lies in the frame of that one, or else with
/// a guess. The page looks meanwhile, and the next question can get what it has found. That is why this waits for news,
/// see `ChromiumNews`.
///
/// But the page keeps a hit on the text of some controls for itself, see `FoundControl.hidesItsText`. So when a menu
/// opens over a button, Chromium can go on naming the button. And if the control itself hides its text, only a hit
/// beside the text can show that it is there. Then the frames tell the rest: this reads what is in view in the page
/// now, and nothing new may lie at the point. And of each control that lay below this one when the labels came, a hit
/// must have shown that it is still there.
struct ChromiumLastLook {
    typealias Place = AppQuestions.Place
    /// Another control at the same point.
    private typealias Other = (element: AXUIElement, frame: DesktopRect)

    let control: FoundControl
    /// See `FoundControls.pageContent`.
    let known: [AXUIElement: ElementFacts]
    let hitTest: ControlHitTest

    /// What Chromium names at this point, if a click there reaches the control. That takes 50 to 80 ms for most
    /// controls.
    ///
    /// - Returns: Also the time of the oldest question that this depends on.
    func look(at point: DesktopPoint) -> (top: AXUIElement, time: UInt64)? {
        // The page names a date as a whole, also at the text of each part of it. And it tells each hit on a list box.
        look(at: point, hidesItsText: control.hidesItsText
            && !questions.wayUp(from: control.element, control.facts).contains {
                $0.facts.isDate || hitTest.isListBox($0, around: control)
            })
    }

    private func look(at point: DesktopPoint, hidesItsText: Bool) -> (top: AXUIElement, time: UInt64)? {
        let others = hidesItsText ? controlsBelow(at: point) : []
        guard var news = ChromiumNews(at: point, of: control, in: known, hitTest) else { return nil }
        let groups = hidesItsText ? placesInTheControl(at: point, in: news.page) : [[]]
        repeat {
            guard let (place, time) = others.isEmpty ? hit(at: groups, &news) : hit(at: point, above: others, &news)
            else {
                if let time = news.waitBesideTheGap() { return (news.page, time) }
                if let named = nameWithoutOtherPlaces(at: point, &news) { return named }
                // If nothing can cover the control, the page is only busy.
                guard isFree(at: point, except: []) else { return nil }
                continue
            }
            // If the page finds something else at the point, that comes right after this hit.
            let end = questions.now() + ControlHitTest.chromiumDelay
            guard hitTest.answer(for: control, at: point, place).reached != nil else { return nil }
            // The frames come after the hit. So they are at least as new, and the hit tells how old the whole is. And
            // if a hit has shown the control or something around it, what lies below that covers nothing.
            guard !hidesItsText && hitTest.isPart(place, of: control.element)
                    || isFree(at: point, except: hidesItsText ? others : controlsBelow(at: point)) else { return nil }
            // If the page has looked at the point itself, it has told everything.
            if !hidesItsText || news.isFromThePoint || news.namesOnlyTheControl(until: end),
               questions.now() - time < ControlLook.lifetime {
                // At the point, Chromium can name the text in the control.
                return (news.last.place.element, time)
            }
            // Something else was named, but that can be an old answer. Or the page was too slow. So this begins again.
        } while news.canGoOn
        return nil
    }

    private var questions: AppQuestions { hitTest.questions }

    /// Places that count like the point, one group after the other.
    ///
    /// Beside most texts, the edges are free. A text that reaches them rarely reaches the corners too. And after a hit
    /// in another control, Chromium guesses what comes last in the page at the point. That helps if the text fills the
    /// control.
    ///
    /// - Parameter page: The page of the control. Another page would not answer in the order of the questions.
    private func placesInTheControl(at point: DesktopPoint, in page: AXUIElement) -> [[DesktopPoint]] {
        let others = known.compactMap { element, facts -> Other? in
            guard [.button, .link].contains(facts.control), let frame = facts.frame, !frame.contains(point)
            else { return nil }
            return (element, frame)
        }.sorted { point.distance(to: $0.frame) < point.distance(to: $1.frame) }
        let neighbors = others.lazy.filter { self.page(of: $0.element) == page }.prefix(3)
        // Only the last answer stays. Some pages begin with links that nobody sees, so that is the nearest one.
        let places = control.corners + neighbors.map(\.frame.center).reversed()
        return [control.edges, places].filter { !$0.isEmpty }
    }

    /// The page around something in view, as far as that was known when the labels came. The outermost page is not
    /// in there, so it ends the way.
    private func page(of element: AXUIElement) -> AXUIElement? {
        sequence(first: element) { known[$0]?.parent }.prefix(1_000).dropFirst().first { known[$0]?.isPage != false }
    }

    /// What the page finds at the control.
    private func hit(at groups: [[DesktopPoint]], _ news: inout ChromiumNews) -> ChromiumNews.Hit? {
        for places in groups {
            if let hit = news.wait(with: places) { return hit }
        }
        return nil
    }

    /// What Chromium names if no other place can change that, for example because the control fills the page. Then
    /// nothing shows how long the page needs, so this gives it some time.
    private func nameWithoutOtherPlaces(
        at point: DesktopPoint, _ news: inout ChromiumNews
    ) -> (top: AXUIElement, time: UInt64)? {
        guard news.namesTheControlWithoutOtherPlaces() else { return nil }
        let end = questions.now() + ChromiumNews.longestDelay
        guard isFree(at: point, except: []), news.namesOnlyTheControl(until: end), let time = news.lastAnswered
        else { return nil }
        return (news.last.place.element, time)
    }

    // MARK: What lay below the control

    /// The other controls that this one still covers at the point, as it did when the labels came. A page can bring one
    /// of them up without a change of its frame, for example a menu that was only transparent until then. And the page
    /// does not tell a hit on the text of that one.
    ///
    /// If the page gives no answer about one of them here, but names it later, there is no click, see `canCover`.
    private func controlsBelow(at point: DesktopPoint) -> [Other] {
        known.filter { $1.canBeSilent && $1.frame?.contains(point) == true }.keys.compactMap { element in
            guard let facts = questions.ask(element, questions.reads.facts), isControl((element, facts)),
                  let frame = facts.frame, frame.contains(point), !isAround(element) else { return nil }
            return (element, frame)
        }
    }

    /// For each of these controls there must be a place where both lie, and where the page names this one now.
    ///
    /// - Returns: What Chromium names at the point then, with the time of the first of these hits.
    private func hit(at point: DesktopPoint, above all: [Other], _ news: inout ChromiumNews) -> ChromiumNews.Hit? {
        // A place on a small one mostly lies on the others too, and then one hit is enough for all of them.
        var others = all.sorted { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        var first: UInt64?
        while let other = others.first {
            var isFound = false
            for place in places(on: other) where !isFound {
                guard let (name, time) = news.wait(with: [place]) else { continue }
                // Then none of them is on top there.
                if news.isFromThePoint { return (name, first ?? time) }
                // One of them can lie in the control, for example its own menu.
                guard let there = hitTest.firstAnswer(at: place),
                      !all.contains(where: { hitTest.isPart(there, of: $0.element) }) else { return nil }
                // Something small can lie there.
                guard hitTest.isPart(there, of: control.element) else { continue }
                isFound = true
                first = first ?? time
                others.removeAll { $0.frame.contains(place) }
                if others.isEmpty { return (name, first ?? time) }
            }
            if !isFound { return nil }
        }
        return nil
    }

    /// Places on both controls. The text of this one rarely reaches its sides, so these come first.
    private func places(on other: Other) -> [DesktopPoint] {
        guard let own = control.ownFrame, let shared = own.intersection(other.frame) else { return [] }
        func inset(_ place: DesktopPoint) -> Double { min(place.x - own.x, own.maxX - place.x) }
        return [shared.y + 2, shared.center.y, shared.maxY - 2].flatMap { y in
            shared.pointsAtTheSides(y).sorted { inset($0) < inset($1) }
        }
    }

    // MARK: The page as it is now

    /// Everything in view. That takes 5 to 30 ms. Nil if the page does not tell all of it.
    private func content() -> [Place]? {
        let way = Array(questions.wayUp(from: control.element, control.facts))
        // A menu can lie in a page around this one. So the whole way up to the window must be known.
        guard way.contains(where: \.facts.isWindow), let page = way.last(where: \.facts.isPage) else { return nil }
        // An element can go while the others are asked. Then the page has changed, and it is read again.
        for _ in 0..<3 {
            guard let elements = questions.ask(page.element, questions.reads.visibleElements),
                  elements.count < LiveAccessibilityReads.visibleElementLimit else { return nil }
            let content = elements.compactMap { element in
                questions.ask(element, questions.reads.facts).flatMap { facts in
                    facts.canBeSilent && !facts.isPlaceKnown ? nil : (element, facts)
                }
            }
            if content.count == elements.count { return content }
        }
        return nil
    }

    /// Whether the frames show nothing that can cover the control there. Chromium gets them together with the hits. So
    /// they are at least as new as the last hit that it knows, also if the page is busy.
    private func isFree(at point: DesktopPoint, except lower: [Other]) -> Bool {
        content().map { !$0.contains { canCover($0, at: point, except: lower) } } == true
    }

    /// Whether this can be on top at the point although no hit has shown it.
    ///
    /// Everything new there can: the page can keep the hit for itself, or it has had no time yet to tell it. Only what
    /// lies in the control and is no control does not count, because a control can change under the pointer. Of what
    /// was there already when the labels came, only another control can cover this one, and only if the page can keep
    /// its hits for itself. It cannot if a hit has just shown that it lies below. What is around this control covers
    /// nothing.
    private func canCover(_ place: Place, at point: DesktopPoint, except lower: [Other]) -> Bool {
        let isNew = known[place.element]?.frame?.contains(point) != true
        guard isNew || place.facts.canBeSilent, place.facts.frame?.contains(point) == true,
              !lower.contains(where: { $0.element == place.element }), !isAround(place.element) else { return false }
        return isControl(place) || isNew && !hitTest.isPart(place, of: control.element)
    }

    /// Whether a click on this counts for itself. If the page does not tell that, it can.
    private func isControl(_ place: Place) -> Bool {
        place.facts.isControlInPage(in: questions.container(of: place.element, place.facts)) != false
    }

    private func isAround(_ element: AXUIElement) -> Bool {
        questions.wayUp(from: control.element, control.facts).contains { $0.element == element }
    }
}
