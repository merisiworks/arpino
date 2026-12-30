import ApplicationServices
import ArpinoCore

/// Why a search has no answer.
enum SearchFailure: Error {
    /// Nobody waits for it anymore.
    case cancelled
    /// There is no window in front, or its app does not answer.
    case noWindow
    /// The chosen place lies outside of the window.
    case outsideWindow
    /// Another window came to the front, or the window moved.
    case windowChanged
    /// Somebody types a password, so no name may be read.
    case typingIsProtected
}

/// What a search has found.
struct FoundControls {
    let window: FrontWindow
    /// Only controls that a click can reach.
    var controls: [FoundControl] = []
    /// See `ControlHitTest`.
    var readsStyles = false
    /// Everything in view in the pages of Chromium.
    var pageContent: [AXUIElement: ElementFacts] = [:]
    /// False if the window can have more controls.
    var isComplete: Bool
    /// False if the app did not tell a name in time.
    var hasAllNames = true
    /// Whether something covers a control, so that it is missing here.
    var hasCoveredControl = false
    /// Whether the cover has gone while the search went on. Then a new search finds more.
    var isUncovered = false
}

/// Searches the front window for controls that a click can reach.
struct ControlSearch {
    /// Quick Mode has this many labels.
    private static let maximumCount = QuickModeCatalog.maximumCandidateCount
    // How long the steps can take, counted from the start.
    static let longestWalk: UInt64 = 1_600_000_000
    static let longestLook: UInt64 = 1_850_000_000
    static let longestSearch: UInt64 = 2_000_000_000
    /// The time for all names together, which most apps tell in 1 to 20 ms. If an app hangs then, its labels need not
    /// wait for them.
    private static let longestNames: UInt64 = 250_000_000
    /// The time between two looks for a web page that is not there yet.
    private static let pagePause: UInt64 = 50_000_000
    /// Up to this number, each control in Chromium gets a hit test.
    private static let fewControls = 8

    let goal: SearchGoal
    let questions: AppQuestions
    let asksChromiumApps: Bool
    private let start: UInt64

    /// The search begins now.
    ///
    /// - Parameter asksChromiumApps: Whether the person lets Arpino ask an app to describe its pages.
    init(for goal: SearchGoal, _ questions: AppQuestions, asksChromiumApps: Bool) {
        self.goal = goal
        self.asksChromiumApps = asksChromiumApps
        start = questions.now()
        self.questions = questions.ending(by: start + Self.longestSearch)
    }

    /// - Parameter waitsForPage: Whether to wait for a web page of this app that is not there yet.
    /// - Returns: The controls, and whether the window should have a web page but shows none.
    func run(waitsForPage: (pid_t) -> Bool) throws(SearchFailure) -> (found: FoundControls, missesPage: Bool) {
        guard let window = questions.frontWindow() else { throw questions.isWanted() ? .noWindow : .cancelled }
        guard window.frame.intersection(goal.area) != nil else { throw .outsideWindow }
        var answer = (found: FoundControls(window: window, isComplete: false), missesPage: false)
        if let control = controlUnderAnchor(in: window) {
            answer.found.controls = [control]
        } else {
            let pages = questions.reads.pageDescription(of: window.process, asksChromiumApps: asksChromiumApps)
            let walk = walk(through: window, pages, waitsForPage: waitsForPage(window.process))
            answer = (reachable(walk, in: window, readsStyles: pages.isOfWholeApp), misses(pages, walk))
            if answer.missesPage { answer.found.isComplete = false }
        }
        if case .labels = goal { try readNames(of: &answer.found) }
        let last = questions.frontWindow()
        guard questions.isWanted() else { throw .cancelled }
        // A slow app can have no time left for this answer. The last look before a click asks again.
        guard last == window || last == nil && !questions.isRunning else { throw .windowChanged }
        return answer
    }

    /// The last key of the grid often chooses a point on a control. Then no other control has to be found. In Chromium
    /// the whole search takes no longer than this hit test.
    private func controlUnderAnchor(in window: FrontWindow) -> FoundControl? {
        let hitTest = hitTest(in: window)
        guard case let .suggestions(query) = goal, query.kind == .automatic,
              let place = hitTest.control(at: query.anchor), !place.facts.isFromChromium,
              let kind = ItemRole(place.facts) == nil ? place.facts.control : .selectableItem,
              var control = FoundControl(place.element, place.facts, kind, in: window, for: goal, questions),
              case let .control(point, _) = hitTest.look(for: control) else { return nil }
        control.click(at: point)
        return control
    }

    private func readNames(of found: inout FoundControls) throws(SearchFailure) {
        let questions = questions.ending(by: questions.now() + Self.longestNames)
        func readName(of control: inout FoundControl) throws(SearchFailure) {
            switch questions.name(of: control) {
            case .name(let name): control.name = name
            case .unnamed: break
            case nil: found.hasAllNames = false
            case .protected: throw .typingIsProtected
            }
        }
        var controls = found.controls
        for index in controls.indices {
            try readName(of: &controls[index])
            for outer in controls[index].outer.indices { try readName(of: &controls[index].outer[outer]) }
        }
        found.controls = controls
    }

    /// If the page is missing, its app gets the request for it, and the walk is made again until the page is there.
    private func walk(
        through window: FrontWindow, _ pages: PageDescription, waitsForPage: Bool
    ) -> ControlWalk {
        let questions = questions.ending(by: start + Self.longestWalk)
        func look() -> ControlWalk {
            ControlWalk(through: window, for: goal, readsStyles: pages.isOfWholeApp, questions)
        }
        func request(_ attribute: String) {
            let reads = questions.reads
            questions.ask(reads.application(window.process)) { reads.requestPages(of: $0, attribute) }
        }
        var walk = look(), hasAsked = false
        if !waitsForPage, misses(pages, walk), case let .onRequest(attribute, _) = pages { request(attribute) }
        while waitsForPage, misses(pages, walk), questions.isRunning {
            if case let .onRequest(attribute, patience) = pages, !hasAsked, questions.now() >= start + patience {
                hasAsked = true
                request(attribute)
            }
            questions.pause(Self.pagePause)
            // The time can end in the middle of this walk. Then the one before counts.
            let next = look()
            if next.hasPage { walk = next }
        }
        return walk
    }

    /// Whether the window should have a web page, but shows none.
    private func misses(_ pages: PageDescription, _ walk: ControlWalk) -> Bool {
        if walk.hasPage || walk.hasOpenMenu { return false }
        return switch pages {
        // The bubbles of Chrome have no page, for example the one that a new bookmark opens.
        case .atFirstQuestion: walk.isFromChromium && (walk.isStandardWindow || !walk.hasControl)
        case .afterAMoment: true
        // An alert of such an app comes from macOS and has buttons. Its other windows have nothing but their page.
        case .onRequest, .never: walk.isFromChromium || !walk.hasControl
        }
    }

    private func hitTest(in window: FrontWindow, readsStyles: Bool = false) -> ControlHitTest {
        ControlHitTest(
            questions: questions.ending(by: start + Self.longestLook), window: window, readsStyles: readsStyles)
    }

    private func reachable(_ walk: ControlWalk, in window: FrontWindow, readsStyles: Bool) -> FoundControls {
        var found = FoundControls(
            window: window, readsStyles: readsStyles, pageContent: walk.pageContent, isComplete: walk.isComplete)
        let hitTest = hitTest(in: window, readsStyles: readsStyles)
        let controls = walk.controls.filter { $0.points.contains(where: goal.area.contains) }
        let usesFrames = controls.count(where: \.facts.isFromChromium) > Self.fewControls
        var cover = ChromiumCover(over: controls, hitTest)
        cover.findCovered()
        func look(at control: FoundControl) -> ControlHitTest.Answer {
            guard usesFrames, control.facts.isFromChromium, !control.canMiss else {
                return hitTest.look(for: control)
            }
            let point = control.points[0]
            return cover.hasWindow(over: control, at: point)
                ? .other(nil) : .control(at: point, by: (control.element, control.facts))
        }
        let known = Set(walk.controls.map(\.element)), hidden = cover.covered.union(cover.choices)
        var firstCovered: FoundControl?
        for var control in controls.sorted(by: goal.ranks) where !hidden.contains(control.element) {
            guard found.controls.count < Self.maximumCount, hitTest.questions.isRunning else {
                found.isComplete = false
                break
            }
            switch look(at: control) {
            case let .control(point, _): control.click(at: point)
            case let .inner(other):
                // Some apps do not name it when they list what is in the outer one. The sidebar button of Weather is
                // like that. If it is disabled, no click reaches either of the two.
                guard !known.contains(other.element), let kind = other.facts.control,
                      let inner = FoundControl(
                          other.element, other.facts, kind, in: window, for: goal, hitTest.questions)
                else { continue }
                control = inner
            case .other:
                firstCovered = firstCovered ?? control
                continue
            // No click reaches it, but nothing covers it either.
            case .nothing: continue
            case .unknown:
                found.isComplete = false
                continue
            }
            guard goal.area.contains(control.points[0]) else { continue }
            control.labelEnd = labelEnd(of: control, hitTest, &cover)
            control.outer = cover.outer[control.element] ?? []
            found.controls.append(control)
        }
        found.hasCoveredControl = firstCovered != nil || !cover.covered.isEmpty
        if case .labels = goal, let firstCovered, case .control = look(at: firstCovered) { found.isUncovered = true }
        return found
    }

    /// The label goes to the end of a wide control if nothing covers it there.
    private func labelEnd(
        of control: FoundControl, _ hitTest: ControlHitTest, _ cover: inout ChromiumCover
    ) -> Double? {
        guard case .labels = goal,
              let end = control.kind.labelEnd(in: control.visibleFrame, clickAt: control.points[0]) else { return nil }
        let place = DesktopPoint(x: end - 12, y: control.points[0].y)
        // In Chromium a hit test takes long, so only a window over the page counts there.
        let isFree = control.facts.isFromChromium
            ? !cover.hasWindow(over: control, at: place) : hitTest.shows(control, at: place)
        return isFree ? end : nil
    }
}
