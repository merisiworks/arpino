import ApplicationServices
import ArpinoCore

/// What Chromium has named at one point, and what that tells about a control there.
///
/// Chromium names the last hit that the page has told. It does not say which question that hit belongs to. But three
/// things are certain:
/// - The page answers in the order of the questions.
/// - At a place beside the control, it always finds the same.
/// - What comes up over the point stays there.
///
/// So only some explanations fit to all names. The control has been on top only if each of these says so.
///
/// This order holds only in the page of the control. A page around that one gets each question first, so it answers
/// earlier.
struct ChromiumAnswers {
    /// Where the page looks.
    enum Place: Hashable {
        /// At the point of the click.
        case point
        /// At another place of the control. The page does not tell every hit on a control.
        case own(DesktopPoint)
        case beside(DesktopPoint)
    }

    struct Question { let place: Place, time: UInt64 }

    /// What Chromium has named at the point, and when.
    struct Name {
        let place: AppQuestions.Place, time: UInt64
        /// The control itself, if this is something in it.
        let element: AXUIElement
        /// Whether this lies in the page of the control.
        let isInThePage: Bool
        /// Whether a click reaches the control if this is on top.
        let isReached: Bool
    }

    /// What is common to all explanations with the same thing over the point.
    private struct Case {
        /// What the page finds beside the control.
        var found: [DesktopPoint: AXUIElement] = [:]
        /// The first question that can still be open.
        var next = 0
        /// The first question that can have shown the control at last.
        var shown: Int?
        /// Whether a question has shown it in each of these explanations.
        var isShown = false

        func or(_ other: Self) -> Self {
            Self(found: found.filter { other.found[$0] == $1 }, next: min(next, other.next),
                 shown: [shown, other.shown].compactMap(\.self).min(), isShown: isShown && other.isShown)
        }
    }

    private let control: AppQuestions.Place
    /// The control and everything around it, up to the outermost page.
    private let around: Set<AXUIElement>
    /// The page of the control.
    private let page: AXUIElement
    /// What lay at the point when the labels came, for example also the page under a menu.
    private let atThePoint: Set<AXUIElement>

    private var asked: [Question] = []
    /// Everything that Chromium has named, one after the other.
    private(set) var names: [Name] = []
    /// How many names there were when the round began.
    private var before = 1
    /// By what covers the point. Nil stands for nothing.
    private var cases: [AXUIElement?: Case] = [nil: Case()]
    /// The longest time that the page has needed.
    private(set) var delay: UInt64 = 0

    init(
        about control: AppQuestions.Place, in around: Set<AXUIElement>, page: AXUIElement, atThePoint: Set<AXUIElement>
    ) {
        self.control = control
        self.around = around
        self.page = page
        self.atThePoint = atThePoint
    }

    // MARK: Questions and names

    mutating func ask(at place: Place, _ time: UInt64) { asked.append(Question(place: place, time: time)) }

    mutating func beginRound() { before = names.count }

    /// Whether Chromium has named something else since the round began.
    var hasNews: Bool { names.count > before }

    /// Adds what Chromium names now.
    mutating func add(_ name: Name) {
        names.append(name)
        // The first name can be an old answer.
        guard names.count > 1 else { return }
        cases = explain(name, after: cases)
        // Then the names before were old answers too, so everything begins again.
        if cases.isEmpty { cases = explain(name, after: [nil: Case()]) }
        if let mark { delay = max(delay, name.time - mark.time) }
    }

    /// What Chromium names now.
    var last: Name { names[names.count - 1] }

    /// The last question at the point that a page with this delay has answered by now.
    func lastAnswered(after delay: UInt64, at now: UInt64) -> UInt64? {
        asked.last { $0.place == .point && $0.time + delay <= now }?.time
    }

    // MARK: What the names tell

    func isControl(_ name: Name) -> Bool { name.element == control.element }
    /// Whether the page names itself at the point. It does that where it does not know what is there, for example at
    /// the space between a picture and a word.
    var isPageNamed: Bool { last.element == page }
    /// Whether this did not lie at the point when the labels came.
    func isNew(_ name: Name) -> Bool { !atThePoint.contains(name.element) }

    /// The question beside the control that has brought the last name, or the first one that can have. Nil as long as
    /// the name of the control would tell nothing after that.
    var mark: Question? {
        // The control can be named because the page finds it at another place, for example in its label.
        guard hasNews, !last.isReached, let free = cases[nil],
              isShown(in: explain(
                  Name(place: control, time: last.time, element: control.element, isInThePage: true, isReached: true),
                  after: cases)) else { return nil }
        return asked[free.next - 1]
    }

    /// The time of the first question that can have shown the control at last. Nil if it is not sure that one has.
    var start: UInt64? { last.isReached ? start(under: nil) : nil }

    /// The same if the page names itself at the point, but has found the control at another place in it.
    var startBesideTheGap: UInt64? { isPageNamed ? start(under: page) : nil }

    private func start(under cover: AXUIElement?) -> UInt64? {
        guard hasNews, isShown(in: cases) else { return nil }
        return cases[cover]?.shown.map { asked[$0].time }
    }

    /// Whether the page has shown the control, whatever explains the names.
    ///
    /// Beside something from elsewhere, the control can be free too, but that tells nothing about the point. Something
    /// around the control can still be on top there: the page itself where it does not know what is there, or a layer
    /// that the tree does not show. But then Chromium names that again right after this hit.
    private func isShown(in cases: [AXUIElement?: Case]) -> Bool {
        !isCoveredFromOutside && !cases.isEmpty
            && cases.allSatisfy { $1.isShown && $0.map(around.contains) != false }
    }

    /// Whether the control is named now, and the page can have found it at the point. If that is certain, `start` tells
    /// since when.
    var canBeShown: Bool { hasNews && last.isReached && cases[nil]?.shown != nil }

    /// Whether something that is not around the control can cover the point.
    var canBeCovered: Bool { cases.keys.contains { $0.map(around.contains) == false } }

    /// Whether a page around the one of the control has named something. It does that only if it has something on top
    /// there. Otherwise the inner page answers, and later answers of that one can be older.
    private var isCoveredFromOutside: Bool { names.dropFirst().contains { !$0.isInThePage } }

    /// Whether something covers the point, whatever explains the names.
    var isCovered: Bool {
        // Nobody knows what something new is.
        isCoveredFromOutside || names.count > 1 && (isNew(last) || cases[nil] == nil)
    }

    /// Whether the names tell nothing yet.
    var isOpen: Bool { !isCovered && !canBeShown }

    // MARK: Explanations

    /// What is left if Chromium names this then.
    private func explain(_ name: Name, after cases: [AXUIElement?: Case]) -> [AXUIElement?: Case] {
        var next: [AXUIElement?: Case] = [:]
        for (cover, old) in cases {
            var places: Set<Place> = []
            // At each place, the first question that can be open leaves the most for what comes later.
            for number in asked.indices[old.next...] where places.insert(asked[number].place).inserted {
                guard let (cover, new) = explain(name, by: number, after: old, under: cover) else { continue }
                next[cover] = next[cover].map(new.or) ?? new
            }
        }
        return next
    }

    /// What follows if this question has brought the name. Nil if it cannot.
    private func explain(
        _ name: Name, by number: Int, after old: Case, under cover: AXUIElement?
    ) -> (cover: AXUIElement?, Case)? {
        let place = asked[number].place
        var new = old
        new.next = number + 1
        if case .beside(let point) = place {
            guard old.found[point].map({ $0 == name.element }) ?? canFind(name, at: point, under: cover)
            else { return nil }
            new.found[point] = name.element
            return (cover, new)
        }
        guard name.isReached else { return cover == nil || cover == name.element ? (name.element, new) : nil }
        if let cover {
            guard case .own(let point) = place, cover == page || frame(of: cover)?.contains(point) != true
            else { return nil }
        }
        // The first of these names can be the answer to an older question. Then all others come after that.
        if old.next > 0 { (new.shown, new.isShown) = (number, true) }
        return (cover, new)
    }

    /// Whether the page can find this beside the control, as far as anybody knows.
    ///
    /// In its label, a page finds the control itself. And an invisible part can make everything much larger than its
    /// frame. The tree does not show where these parts are.
    private func canFind(_ name: Name, at place: DesktopPoint, under cover: AXUIElement?) -> Bool {
        guard name.isReached else { return true }
        // Something else stands for the control only where Chromium draws it itself, and that has no such parts.
        guard isControl(name) || name.place.facts.frame?.contains(place) == true else { return false }
        guard let cover else { return true }
        // If something around the control covers the point, that is a layer that the tree does not show. It covers the
        // other parts of the control too.
        return !around.contains(cover) && frame(of: cover)?.contains(place) != true
    }

    private func frame(of element: AXUIElement) -> DesktopRect? {
        names.last { $0.element == element }?.place.facts.frame
    }
}
