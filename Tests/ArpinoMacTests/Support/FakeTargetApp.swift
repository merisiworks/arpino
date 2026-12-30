import ApplicationServices

@testable import ArpinoCore
@testable import ArpinoMac

/// An element of the fake app: the window, a button, a text or something else. Tests know it by its number: 1 for the
/// first one that they add, and so on.
struct FakeElement {
    var role: String
    var subrole: String?
    /// Nil: the app does not say it.
    var isEnabled: Bool? = true
    var frame: DesktopRect?
    /// Whether the app tells the frame.
    var isPlaceKnown = true
    /// What others can do with it.
    var actions: [String] = []
    /// The values that others can change.
    var settable: Set<String> = []
    /// The magnifier, if this is a search field.
    var searchButton: Int?
    var title: String?
    var help: String?
    /// The names of its styles, if it is in a web page.
    var styles: [String] = []
    /// Whether this pop-up button shows its choices.
    var isExpanded = false
    /// How far its knob has gone, if this is a slider and the app tells it.
    var position: Double?
    /// The places of its letters, if this is a text and the app tells them. They count from its upper left corner.
    var letters: [DesktopRect]?
    /// The place of its text, if Chromium does not tell a hit on it, see `FoundControl.hidesItsText`.
    var hiddenText: DesktopRect?
    /// What the app names for a hit on it. In Chromium, the label of a radio button names that button, for example.
    var namedAs: Int?
    /// The app that shows it.
    var process = FakeTargetApp.process
    /// The frame of the window that macOS has for it, if that is another one than its app tells. A menu is like that.
    var frameForMacOS: DesktopRect?
    var parent: Int?
    /// Whether the app tells what is around it.
    var isParentKnown = true
    var children: [Int] = []

    /// Whether the app can press it. That makes an item of a row, a cell or an image.
    var reactsToClick: Bool {
        get { actions.contains(kAXPressAction) }
        set { actions = newValue ? [kAXPressAction] : [] }
    }
}

extension PageDescription {
    static let ofElectron = PageDescription.onRequest(
        attribute: "AXManualAccessibility", patience: 1_000 * FakeTargetApp.millisecond)
    static let ofSpotify = PageDescription.onRequest(attribute: "AXEnhancedUserInterface", patience: 0)
}

/// An app in memory, in place of the Accessibility API. Each question costs a millisecond on the clock of this fake, so
/// the time limits of a search need no waiting.
///
/// A test builds a window. Then it can change single answers, or let something happen in the middle of a search.
/// Afterwards it can look at what the app was asked.
final class FakeTargetApp: AccessibilityReading, @unchecked Sendable {
    enum Question {
        case focusedApplication, focus, window, titleBarButtons, facts, children, isWebView, visibleRows
        case visibleElements, styles, searchButton, actions, canSet, isExpanded, position, letter, top, name
        case requestPages
    }

    struct Message {
        /// 0 is the app itself, or the whole screen.
        let element: Int
        let question: Question
        /// How many nanoseconds the app has for the answer.
        let timeout: UInt64
    }

    static let process: pid_t = 700
    /// Another app, for example the one that shows the notifications.
    static let otherProcess: pid_t = 800
    static let millisecond: UInt64 = 1_000_000

    let clock: Locked<UInt64>
    private let lock = NSLock()

    init(clock: Locked<UInt64> = Locked(1_000_000_000)) { self.clock = clock }

    // MARK: What the app answers

    var elements: [Int: FakeElement] = [:]
    /// Whether the app gets the keys.
    var isInFront = true
    var focusedWindow: Int?
    var isInFullScreen = false
    var focusedElement: Int?
    /// A window on the level of menus. Its frame is the frame of this element.
    var menuLevelWindow: Int?
    /// The windows above the one in front, for example notifications. The topmost comes first.
    var windowsAbove: [Int] = []
    /// The windows that macOS leaves out when it lists all of them.
    var unlisted: Set<Int> = []
    /// What macOS lists instead of the windows that the elements stand for.
    var windows: (@Sendable () -> [WindowOnTop])?
    var titleBarButtons: [Int] = []
    var visibleRows: [Int: [Int]] = [:]
    /// When the app describes its web pages.
    var pageDescription = PageDescription.atFirstQuestion
    /// The groups around a page in Safari.
    var webViews: Set<Int> = []
    /// What a page answers when it is asked for the elements in view. Without an entry it gives all of them.
    var pageAnswers: [Int: [Int]] = [:]
    /// The pages that do not answer this question.
    var pagesWithoutSearch: Set<Int> = []
    /// Whether this is a browser like Chrome, or another app that is built on Chromium.
    var isFromChromium = false
    /// How long a page in Chromium needs to find what is on top.
    var hitTime = 20 * millisecond
    /// Whether the page looks at one point after the other. Then each hit waits for the ones before it.
    var findsHitsInTurn = false
    /// Whether the page keeps each answer until the next question, as some pages do while they load.
    var keepsAnswers = false
    /// When a script keeps such a page busy. An answer that would come in this time comes at its end.
    var busyTimes: [(start: UInt64, end: UInt64)] = []
    /// How long a page needs that holds another one. It gets each question first, so its answers can come before older
    /// ones of the other page. Nil if there is only one page.
    var outerHitTime: UInt64?
    /// Chromium names these elements at every point of the ones in them, as it does for a video with its buttons.
    var closedElements: Set<Int> = []
    /// The places at which Chromium names the options of such a list box themselves, see `addListBox`.
    var optionTexts: [Int: DesktopRect] = [:]
    /// The elements that a click can reach, from the top to the bottom. Without this, a child lies on its parent and on
    /// the children before it.
    var layers: [Int]?
    /// The app names this element wherever the point is in the one around it.
    var alwaysNamed: Int?
    /// Whether a password field has the keyboard.
    var secureInput: @Sendable () -> Bool = { false }

    /// The app answers these with an error, at once.
    var failing: Set<Question> = []
    var messageCost = millisecond
    /// How long the app works before its first answer about an element. The work begins with the first question, and it
    /// goes on when nobody waits anymore.
    var work: [Int: UInt64] = [:]
    static let forever: UInt64 = 3_600_000_000_000
    private var workEnds: [Int: UInt64] = [:]

    /// Happens before the app answers a message, on the queue of the search. The time that it takes counts too.
    var onMessage: (@Sendable (FakeTargetApp, Message) -> Void)?

    // MARK: What the app was asked

    private var sent: [Message] = []
    private var timeouts: [Int: UInt64] = [:]
    var messages: [Message] { lock.withLock { sent } }
    /// The elements that got this question, in the order of the messages.
    func asked(_ question: Question) -> [Int] { messages.filter { $0.question == question }.map(\.element) }
    /// The points at which macOS was asked what is on top.
    private(set) var hitTests: [DesktopPoint] = []
    /// Those of them that the search took for places in a window of Arpino.
    private(set) var ownHitTests: [DesktopPoint] = []

    // MARK: Reports

    private var listeners: [Int: @Sendable () -> Void] = [:]
    private var lastListener = 0
    /// How many wait for a change of the window.
    var listenerCount: Int { lock.withLock { listeners.count } }

    func observe(_ window: FrontWindow, _ changed: @escaping @Sendable () -> Void) -> MacCancellation {
        let listener = lock.withLock {
            lastListener += 1
            listeners[lastListener] = changed
            return lastListener
        }
        return MacCancellation { [self] in lock.withLock { listeners[listener] = nil } }
    }

    /// The app says that its window has moved or closed, or that another one gets the keys.
    func reportChange() { for listener in lock.withLock({ listeners.values }) { listener() } }

    // MARK: The tokens

    /// macOS gives no process such a high number. So this token stands for no app, and nobody can send a message to it.
    private static let firstToken: pid_t = 1_000_000

    static func token(_ number: Int) -> AXUIElement { AXUIElementCreateApplication(firstToken + pid_t(number)) }

    static func number(_ token: AXUIElement) -> Int {
        var process: pid_t = 0
        AXUIElementGetPid(token, &process)
        return Int(process - firstToken)
    }

    // MARK: Questions without a message

    func application(_ process: pid_t) -> AXUIElement { Self.token(0) }
    func process(of element: AXUIElement) -> pid_t? { elements[Self.number(element)]?.process }
    func secureInputIsActive() -> Bool { secureInput() }
    func setTimeout(_ seconds: Float, for element: AXUIElement) {
        timeouts[Self.number(element)] = Self.nanoseconds(seconds)
    }

    func pageDescription(of process: pid_t, asksChromiumApps: Bool) -> PageDescription {
        if case .onRequest = pageDescription, !asksChromiumApps { return .never }
        return pageDescription
    }

    func windowOnMenuLevel() -> WindowOnTop? { menuLevelWindow.flatMap(window(around:)) }

    /// The number of a window is the number of its element.
    func windowsOnScreen() -> [WindowOnTop] {
        if let windows { return windows() }
        let front = [menuLevelWindow].compactMap { $0 } + windowsAbove
            + [focusedWindow].compactMap { $0 }.filter { !windowsAbove.contains($0) }
        let all = elements.filter { $1.parent == nil || $1.frameForMacOS != nil }.keys.sorted()
        return (front + all.filter { !front.contains($0) }).filter { !unlisted.contains($0) }
            .compactMap(window(around:))
    }

    // MARK: Messages

    /// A `Float` is not exact enough for nanoseconds.
    private static func nanoseconds(_ seconds: Float) -> UInt64 {
        UInt64((Double(seconds) * 1_000_000).rounded()) * 1_000
    }

    /// The number of the element. Nil if the app does not answer in time.
    private func answer(_ token: AXUIElement, _ question: Question, waiting seconds: Float? = nil) -> Int? {
        let element = Self.number(token), timeout = seconds.map(Self.nanoseconds) ?? timeouts[element] ?? 0
        let message = Message(element: element, question: question, timeout: timeout)
        lock.withLock { sent.append(message) }
        let start = clock.value, workEnd = workEnds[element] ?? start + (work[element] ?? 0)
        workEnds[element] = workEnd
        onMessage?(self, message)
        let answerTime = max(clock.value, workEnd) + messageCost, isInTime = answerTime <= start + timeout
        clock.value = isInTime ? answerTime : max(clock.value, start + timeout)
        return isInTime && !failing.contains(question) ? element : nil
    }

    private func ask<Answer>(
        _ token: AXUIElement, _ question: Question, _ read: (FakeElement) -> Answer?
    ) -> Answer? {
        answer(token, question).flatMap { elements[$0] }.flatMap(read)
    }

    func focusedApplication(waiting seconds: Float) -> AXUIElement? {
        answer(Self.token(0), .focusedApplication, waiting: seconds).flatMap { isInFront ? Self.token($0) : nil }
    }

    func focus(in application: AXUIElement) -> (window: AXUIElement?, element: AXUIElement?)? {
        answer(application, .focus).map { _ in (focusedWindow.map(Self.token), focusedElement.map(Self.token)) }
    }

    func window(_ element: AXUIElement) -> FrontWindow? {
        ask(element, .window) { window in
            window.frame.map {
                FrontWindow(element: element, process: window.process, frame: $0, isInFullScreen: isInFullScreen)
            }
        }
    }

    func titleBarButtons(of window: AXUIElement) -> [AXUIElement]? {
        answer(window, .titleBarButtons).map { _ in titleBarButtons.map(Self.token) }
    }

    func facts(of element: AXUIElement) -> ElementFacts? {
        ask(element, .facts) {
            ElementFacts(role: $0.role, subrole: $0.subrole, isEnabled: $0.isEnabled,
                         frame: $0.isPlaceKnown ? $0.frame : nil,
                         parent: $0.isParentKnown ? $0.parent.map(Self.token) : nil,
                         isFromChromium: isFromChromium && $0.process == Self.process && $0.role != kAXWindowRole,
                         isPlaceKnown: $0.isPlaceKnown)
        }
    }

    func children(of element: AXUIElement) -> [AXUIElement]? { ask(element, .children) { $0.children.map(Self.token) } }

    func isWebView(_ group: AXUIElement) -> Bool? { answer(group, .isWebView).map(webViews.contains) }

    func visibleRows(of table: AXUIElement) -> [AXUIElement]? {
        answer(table, .visibleRows).flatMap { visibleRows[$0] }?.map(Self.token)
    }

    func visibleElements(of page: AXUIElement) -> [AXUIElement]? {
        answer(page, .visibleElements).flatMap {
            pagesWithoutSearch.contains($0) ? nil : pageAnswers[$0] ?? inView(of: $0)
        }?.map(Self.token)
    }

    func styles(of element: AXUIElement) -> [String]? { ask(element, .styles, \.styles) }

    func searchButton(of field: AXUIElement) -> AXUIElement? {
        ask(field, .searchButton, \.searchButton).map(Self.token)
    }

    func actions(of element: AXUIElement) -> [String]? { ask(element, .actions, \.actions) }

    func canSet(_ attribute: String, of element: AXUIElement) -> Bool? {
        ask(element, .canSet) { $0.settable.contains(attribute) }
    }

    func isExpanded(_ button: AXUIElement) -> Bool? { ask(button, .isExpanded, \.isExpanded) }

    func position(of slider: AXUIElement) -> Double? {
        secureInput() ? nil : ask(slider, .position) { $0.role == kAXSliderRole ? $0.position : nil }
    }

    func letterCount(of text: AXUIElement) -> Int? {
        ask(text, .letter) { $0.role == kAXStaticTextRole ? $0.letters?.count : nil }
    }

    func letter(_ number: Int, of text: AXUIElement) -> DesktopRect? {
        ask(text, .letter) {
            guard let frame = $0.frame, let letter = $0.letters?[number] else { return nil }
            return DesktopRect(
                x: frame.x + letter.x, y: frame.y + letter.y, width: letter.width, height: letter.height)
        }
    }

    func name(of element: AXUIElement, role: String) -> ControlName? {
        ControlName.read(
            secureInputIsActive: secureInput, copy: { ask(element, .name) { $0 } },
            strings: { $0.role == role ? [$0.title, $0.help].compactMap { $0 } : [] })
    }

    func requestPages(of application: AXUIElement, _ attribute: String) { _ = answer(application, .requestPages) }

    private func inView(of page: Int) -> [Int] {
        guard let element = elements[page], let window = focusedWindow.flatMap({ elements[$0]?.frame })
        else { return [] }
        return element.children.flatMap { child -> [Int] in
            let isInView = elements[child]?.frame?.intersection(window) != nil
            return (isInView ? [child] : []) + inView(of: child)
        }
    }

    // MARK: What is on top

    /// What Chromium has found last, and what its pages are still about to tell. A page and all pages in it share that.
    private var hits: [Int: Int] = [:], nextHits: [(page: Int, element: Int, time: UInt64)] = []
    /// When the page has told all hits so far.
    private var hitsEnd: UInt64 = 0

    func hit(at point: DesktopPoint, isOwn: Bool, waiting seconds: Float) -> Hit? {
        guard answer(Self.token(0), .top, waiting: seconds) != nil else { return nil }
        lock.withLock {
            hitTests.append(point)
            if isOwn { ownHitTests.append(point) }
        }
        return top(at: point, isQuestion: true).map { .element(Self.token($0)) } ?? .nothing
    }

    /// The window that gets a click at the point, as macOS knows it.
    func window(at point: DesktopPoint) -> WindowOnTop? {
        top(at: point, isQuestion: false).flatMap(window(around:))
    }

    private func window(around number: Int) -> WindowOnTop? {
        let way = Array(wayUp(from: number))
        guard let number = way.first(where: { elements[$0]?.frameForMacOS != nil }) ?? way.last,
              let window = elements[number], let frame = window.frameForMacOS ?? window.frame else { return nil }
        return WindowOnTop(number: number, process: window.process, frame: frame)
    }

    private func top(at point: DesktopPoint, isQuestion: Bool) -> Int? {
        let above = ([menuLevelWindow].compactMap { $0 } + windowsAbove).first { topElement(at: point, in: $0) != nil }
        /// What comes last in the window there.
        func last() -> Int? { (above ?? focusedWindow).flatMap { topElement(at: point, in: $0) } }
        let top = if above == nil, let layers {
            layers.first { elements[$0]?.frame?.contains(point) == true }
        } else {
            last()
        }
        if isQuestion, let alwaysNamed, let around = elements[alwaysNamed]?.parent, let top,
           wayUp(from: top).contains(around) { return alwaysNamed }
        guard isQuestion, let top else { return top }
        guard isFromChromium, let page = outerPage(around: top) else { return elements[top]?.namedAs ?? top }
        // In a page, Chromium looks for the true answer and has it a little later. It does not wait for that: it
        // answers with what it has found last, if the point lies in its frame, or else with a guess. The guess is what
        // comes last in the page.
        while let next = nextHits.first, clock.value >= next.time {
            hits[next.page] = next.element
            nextHits.removeFirst()
        }
        let isInner = wayUp(from: top).first { elements[$0]?.role == "AXWebArea" } != page
        var time = if let outerHitTime, !isInner { clock.value + outerHitTime } else { timeOfNextHit() }
        if outerHitTime == nil || isInner { hitsEnd = time }
        func add(_ page: Int, _ element: Int, _ time: UInt64) {
            nextHits.insert((page, element, time), at: nextHits.firstIndex { $0.time > time } ?? nextHits.count)
        }
        if keepsAnswers {
            let kept = nextHits.filter { $0.time == .max }
            nextHits.removeAll { $0.time == .max }
            for hit in kept { add(hit.page, hit.element, time) }
            time = .max
        }
        if elements[top]?.hiddenText?.contains(point) != true {
            let closed = optionTexts[top]?.contains(point) == true
                ? nil : Array(wayUp(from: top)).last(where: closedElements.contains)
            let named = elements[top]?.namedAs ?? closed ?? top
            add(page, named, time)
        }
        if let hit = hits[page], elements[hit]?.frame?.contains(point) == true { return hit }
        return (above ?? focusedWindow).flatMap { topElement(at: point, in: $0, byFrames: true) }
    }

    /// When the page has found what is on top, if somebody asks now.
    private func timeOfNextHit() -> UInt64 {
        func free(_ time: UInt64) -> UInt64 { busyTimes.first { $0.start <= time && time < $0.end }?.end ?? time }
        return free((findsHitsInTurn ? free(max(clock.value, hitsEnd)) : clock.value) + hitTime)
    }

    /// From now on, Chromium knows this hit or none. Nothing comes anymore that somebody has asked before.
    func forgetHits(but hit: Int? = nil) {
        (hits, nextHits, hitsEnd) = ([:], [], 0)
        if let hit, let page = outerPage(around: hit) { hits[page] = hit }
    }

    private func outerPage(around number: Int) -> Int? {
        Array(wayUp(from: number)).last { elements[$0]?.role == "AXWebArea" }
    }

    private func wayUp(from number: Int) -> some Sequence<Int> {
        sequence(first: number) { self.elements[$0]?.parent }
    }

    /// - Parameter byFrames: Whether an element that does not hold the point hides everything in it.
    private func topElement(at point: DesktopPoint, in number: Int, byFrames: Bool = false) -> Int? {
        guard let element = elements[number] else { return nil }
        let holdsPoint = element.frame?.contains(point) == true
        if byFrames, !holdsPoint { return nil }
        for child in element.children.reversed() {
            if let top = topElement(at: point, in: child, byFrames: byFrames) { return top }
        }
        return holdsPoint ? number : nil
    }

    // MARK: Building a window

    /// The window gets the focus.
    @discardableResult
    func addWindow(_ frame: DesktopRect = DesktopRect(x: 100, y: 100, width: 1_600, height: 1_000)) -> Int {
        let window = add(kAXWindowRole, frame, in: nil, subrole: kAXStandardWindowSubrole)
        focusedWindow = window
        return window
    }

    /// A menu opens. While it is open, the app names no window.
    @discardableResult
    func addMenu(_ frame: DesktopRect) -> Int {
        let menu = add(kAXMenuRole, frame, in: nil)
        elements[menu]?.frameForMacOS = DesktopRect(
            x: frame.x - 75, y: frame.y - 75, width: frame.width + 150, height: frame.height + 150)
        menuLevelWindow = menu
        return menu
    }

    /// A window of another app, above all others.
    @discardableResult
    func addNotification(_ frame: DesktopRect) -> Int {
        let window = addPanel(frame)
        elements[window]?.process = Self.otherProcess
        return window
    }

    /// Another window of this app that lies above its front window without getting the keys, such as an inspector.
    @discardableResult
    func addPanel(_ frame: DesktopRect) -> Int {
        let window = add(kAXWindowRole, frame, in: nil)
        windowsAbove.append(window)
        return window
    }

    /// A sheet or a popover lies in a window of its own, but the app names something around it: the window at which the
    /// sheet hangs, or the button that opens the popover. Until such a window gets the keys, the one behind it is in
    /// front.
    @discardableResult
    func addAttached(_ role: String, _ frame: DesktopRect, to parent: Int) -> Int {
        let window = add(role, frame, in: parent)
        elements[window]?.frameForMacOS = frame
        windowsAbove.append(window)
        return window
    }

    /// A window of its own that the front window names as a part of itself. Chrome has such windows for its bubbles.
    func addBubble(_ frame: DesktopRect) -> Int {
        let window = addPanel(frame)
        if let focusedWindow { elements[focusedWindow]?.children.append(window) }
        return window
    }

    /// The list under the address field of Chrome lies in such a window too.
    ///
    /// - Returns: The list, which is a page.
    func addAddressList(_ frame: DesktopRect) -> Int { add("AXWebArea", in: addBubble(frame)) }

    /// Without a frame, the element is as large as its parent. It belongs to the app of its parent.
    @discardableResult
    func add(
        _ role: String = kAXGroupRole, _ frame: DesktopRect? = nil, in parent: Int? = 1, subrole: String? = nil,
        title: String? = nil, reactsToClick: Bool = false
    ) -> Int {
        let number = elements.count + 1
        var element = FakeElement(
            role: role, subrole: subrole, frame: frame ?? parent.flatMap { elements[$0]?.frame }, title: title,
            parent: parent)
        element.process = parent.flatMap { elements[$0]?.process } ?? Self.process
        element.reactsToClick = reactsToClick
        elements[number] = element
        if let parent { elements[parent]?.children.append(number) }
        return number
    }

    /// A player for videos or sounds, as Chromium describes it, with the slider for its time.
    func addPlayer(_ frame: DesktopRect? = nil, in parent: Int, time: DesktopRect) -> (player: Int, slider: Int) {
        let player = add(kAXGroupRole, frame, in: parent)
        elements[player]?.settable = [kAXFocusedAttribute]
        return (player, add(kAXSliderRole, time, in: player))
    }

    /// A list box that Chromium draws itself, full of options. It names an option only at its text, and the whole list
    /// box at all other places in it.
    ///
    /// - Parameter textWidth: The texts begin at the left.
    func addListBox(_ frame: DesktopRect, in parent: Int, textWidth: Double) -> (list: Int, options: [Int]) {
        let list = add(kAXListRole, frame, in: parent, reactsToClick: true)
        closedElements.insert(list)
        let options = stride(from: frame.y + 1, to: frame.maxY - 1, by: 20).map { y in
            let row = DesktopRect(x: frame.x + 1, y: y, width: frame.width - 2, height: 20)
            let option = add(kAXStaticTextRole, row, in: list, reactsToClick: true)
            optionTexts[option] = DesktopRect(x: row.x + 2, y: y, width: textWidth, height: 20)
            return option
        }
        for element in [list] + options { elements[element]?.settable = [kAXFocusedAttribute] }
        return (list, options)
    }

    /// The element comes before the others in the one around it, so they lie over it.
    func listFirst(_ number: Int) {
        guard let parent = elements[number]?.parent, let others = elements[parent]?.children else { return }
        elements[parent]?.children = [number] + others.filter { $0 != number }
    }

    /// The element and everything in it lies over all others, although it can come early in the page.
    func raise(_ number: Int) {
        func all(_ number: Int) -> [Int] { (elements[number]?.children ?? []).reversed().flatMap(all) + [number] }
        layers = all(number) + (focusedWindow.map(all) ?? [])
    }

    func move(_ number: Int, by x: Double, _ y: Double = 0) {
        guard let frame = elements[number]?.frame else { return }
        elements[number]?.frame = DesktopRect(
            x: frame.x + x, y: frame.y + y, width: frame.width, height: frame.height)
    }

    /// A window with buttons of 30 × 30 points in rows of 32. The window is element 1. The first button is element 2,
    /// and its middle is at (135, 135). The next buttons follow at a distance of 45 points.
    static func withButtons(_ count: Int, clock: Locked<UInt64> = Locked(1_000_000_000)) -> FakeTargetApp {
        let app = FakeTargetApp(clock: clock)
        app.addWindow()
        for index in 0..<count {
            app.add(kAXButtonRole, DesktopRect(
                x: 120 + Double(index % 32) * 45, y: 120 + Double(index / 32) * 45, width: 30, height: 30))
        }
        return app
    }
}
