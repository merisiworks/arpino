import CoreGraphics
@testable import ArpinoCore
import Foundation
import Testing

@testable import ArpinoMac

/// Quick Mode from the keys to the click.
///
/// The person opens Quick Mode, picks a control by its label or by its name, and Space clicks it. Until macOS has the
/// click, the page can scroll, and the person can press a shortcut. Then the click must not go to a place that the
/// person did not mean.
@MainActor
struct QuickModeClickTests {
    enum Pick: CaseIterable { case byLabel, byName }

    /// A person in front of a page with one button.
    @MainActor
    private final class Person {
        let page = ScrollingPage(), window = ManualWindow()
        let provider: RecordedQuickMode
        let stage: RuntimeStage
        let events: FakeEventStream
        private let pick: Pick

        init(_ pick: Pick = .byLabel) {
            self.pick = pick
            let page = page
            page.app.elements[2]?.title = pick == .byName ? "Save" : nil
            provider = RecordedQuickMode(MacQuickModeProvider(
                searcher: ControlSearcher(page.app, pageMotion: page.motion)))
            stage = RuntimeStage(clock: page.clock, quickModeProvider: provider)
            events = FakeEventStream(runtime: stage.runtime, pageMotion: page.motion)
        }

        /// Opens Quick Mode. Afterwards the person sees the label.
        func openQuickMode(in window: ManualWindow? = nil) async throws {
            let earlier = provider.searches.values.count
            stage.press("Space", [.command, .control, .shift])
            stage.release("Space")
            try stage.windows.latest().find(window ?? self.window)
            try #require(await eventually { provider.searches.values.count > earlier })
            try #require(stage.frame?.quickMode?.hints.count == 1)
        }

        /// Picks the button and clicks it. Returns where a click on its label goes.
        func pickButton(isPicked: Bool = false) throws -> DesktopPoint {
            let point = try #require(provider.searches.values.last?.labels?.candidates.first?.point)
            if !isPicked { for key in pick == .byLabel ? ["A"] : ["Slash", "S"] { stage.tap(key) } }
            stage.tap("Space")
            return point
        }

        /// After the page has moved, the label comes back on the button, and a click goes there. If a click on the
        /// button was refused, the name that has found it still counts.
        func clickTheNewLabel(search: Int = 2, afterARefusal: Bool = false) async throws {
            let earlier = stage.pointer.events.count, isPicked = afterARefusal && pick == .byName
            page.app.onMessage = nil
            try #require(await eventually { provider.searches.values.count == search })
            #expect(stage.labels == ["A"] && stage.chosenLabel == (isPicked ? "A" : nil))
            #expect(stage.quickStatus.contains("Nothing was clicked") == afterARefusal)
            // Until then, a key can still be meant for the old label.
            stage.advance(by: .milliseconds(400))
            let point = try pickButton(isPicked: isPicked)
            #expect(page.button.contains(point))
            #expect(Array(stage.pointer.primitives.dropFirst(earlier)) == .click(at: point))
            stage.expectAtRest()
        }

        /// The page stands still, and nothing disturbs the person anymore. They try again.
        func tryAgain() async throws {
            page.app.onMessage = nil
            page.clock.advance(by: PageMotion.pause)
            let earlier = stage.pointer.events.count
            try await openQuickMode(in: ManualWindow())
            let point = try pickButton()
            #expect(page.button.contains(point), "the button has another place now")
            #expect(Array(stage.pointer.primitives.dropFirst(earlier)) == .click(at: point))
            stage.expectAtRest()
        }

        enum Step { case move, press, release }

        /// Runs the action when this step of the click is about to happen, before Arpino asks for the last time whether
        /// it may.
        func before(_ step: Step, _ action: @escaping @Sendable () -> Void) {
            stage.pointer.once(.preparing, of: { event in
                switch event.primitive {
                case .move: step == .move
                case .buttonDown: step == .press
                case .buttonUp: step == .release
                default: false
                }
            }, action)
        }

        /// Runs the action when the pointer is at the button and the app is asked what gets the click.
        func duringTheLastQuestion(_ action: @escaping @Sendable () -> Void) {
            let hook = Hook()
            page.app.onMessage = { if $1.question == .top { hook.pass() } }
            hook.once(action)
        }

        /// The messages near the pointer that tell why nothing was clicked.
        var notices: [String] {
            var notice = ClosingNotice()
            return stage.statuses.compactMap { status in
                let step = notice.take(status, phase: .ready)
                return if case .show(let words) = step { words } else { nil }
            }
        }
    }

    // MARK: Scrolling

    @Test("If the page scrolls before the click key, the label comes back on the button, and the click goes there",
          arguments: Pick.allCases)
    func pageScrollsBeforeTheClickKey(_ pick: Pick) async throws {
        let person = Person(pick)
        try await person.openQuickMode()
        person.stage.tap("A")
        person.events.scroll(.wheel)
        person.page.move()
        try await person.clickTheNewLabel()
    }

    /// When the page scrolls after the click key.
    enum Scroll: CaseIterable {
        case wheelBeforeTheMove, wheelBeforeThePress
        /// Arpino has just asked what gets the click. The app moves its page only after its answer.
        case wheelDuringTheLastQuestion
        /// The page stands still again before the press, but not at its old place.
        case glideThatEndsBeforeThePress
        /// Arpino sees only the last event of the movement.
        case endOfAGlideBeforeThePress

        var events: [ScrollKind] {
            switch self {
            case .wheelBeforeTheMove, .wheelBeforeThePress, .wheelDuringTheLastQuestion: [.wheel]
            case .glideThatEndsBeforeThePress: [.coasting, .coastingEnds]
            case .endOfAGlideBeforeThePress: [.coastingEnds]
            }
        }
    }

    @Test("The same is true until the button goes down", arguments: Scroll.allCases, Pick.allCases)
    func pageScrollsDuringTheClick(_ scroll: Scroll, _ pick: Pick) async throws {
        let person = Person(pick), page = person.page, listener = person.events
        try await person.openQuickMode()
        let scrolls: @Sendable () -> Void = { for event in scroll.events { listener.scroll(event) } }
        switch scroll {
        case .wheelBeforeTheMove: person.before(.move) { scrolls(); page.move() }
        case .wheelDuringTheLastQuestion: person.duringTheLastQuestion(scrolls)
        default: person.before(.press) { scrolls(); page.move() }
        }
        let point = try person.pickButton()
        #expect(person.stage.pointer.primitives == (scroll == .wheelBeforeTheMove ? [] : [.move(to: point)]))
        let status = person.stage.quickStatus
        #expect(status.contains("The control changed · Nothing was clicked · ") && status.contains("Loading"))
        #expect(person.notices.isEmpty, "the overlay says it already")
        if scroll == .wheelDuringTheLastQuestion { page.move() }
        try await person.clickTheNewLabel(afterARefusal: true)
    }

    /// Arpino hears of the end of a glide, and then new labels come once more. That end can come late, and the page can
    /// be still again long before. Then the row with the button can show something else in the same place.
    @Test("While the page glides, Quick Mode clicks nothing. It stays open and says that the control changed",
          arguments: [(Person.Step.move, false), (.press, false), (.move, true), (.press, true)], Pick.allCases)
    private func pageGlides(_ glide: (before: Person.Step, isOver: Bool), _ pick: Pick) async throws {
        let person = Person(pick), listener = person.events, page = person.page
        try await person.openQuickMode()
        person.before(glide.before) {
            listener.scroll(.coasting)
            if glide.isOver { page.clock.advance(by: PageMotion.pause) } else { page.move() }
        }
        let point = try person.pickButton()
        #expect(person.stage.pointer.primitives == (glide.before == .move ? [] : [.move(to: point)]))
        #expect(person.stage.quickStatus.contains("The control changed · Nothing was clicked · "))
        #expect(person.stage.labels.isEmpty && person.notices.isEmpty, "the overlay says it already")
        person.events.scroll(.coastingEnds)
        try await person.clickTheNewLabel(search: 3, afterARefusal: true)
    }

    @Test("A click that has begun is completed, also if the page scrolls meanwhile")
    func pageScrollsBeforeTheRelease() async throws {
        let person = Person(), page = person.page, listener = person.events
        try await person.openQuickMode()
        person.before(.release) {
            listener.scroll(.wheel)
            page.move()
        }
        let point = try person.pickButton()
        #expect(person.stage.pointer.primitives == .click(at: point))
        #expect(person.notices.isEmpty)
        person.stage.expectAtRest()
    }

    // MARK: Keys

    enum Key: CaseIterable {
        case shortcutBeforeTheMove, shortcutBeforeThePress
        /// The app is just saying what gets the click.
        case shortcutDuringTheLastQuestion
        /// Caps Lock is on. It changes the flags of every key.
        case shortcutWithCapsLock
        /// The press is done, and the release has to follow.
        case shortcutBeforeTheRelease
        case digitWithCapsLock

        /// Whether the click is made all the same.
        var clicks: Bool { self == .shortcutBeforeTheRelease || self == .digitWithCapsLock }
    }

    @Test("A shortcut after the pick goes to the app in front, and nothing is clicked. A plain key does not matter",
          arguments: Key.allCases)
    func keyAfterThePick(_ key: Key) async throws {
        let person = Person(), listener = person.events
        try await person.openQuickMode()
        let command = 55, capsLock = 57, one = 18
        /// Whether the app in front got the press and the release of the key.
        let delivered = Collector<[Bool]>()
        let shortcut: @Sendable (CGEventFlags) -> Void = { flags in
            listener.modifier(command, to: flags.union(.maskCommand))
            delivered.append(listener.key(one, with: flags.union(.maskCommand)))
            listener.modifier(command, to: flags)
        }
        switch key {
        case .shortcutBeforeTheMove: person.before(.move) { shortcut([]) }
        case .shortcutBeforeThePress: person.before(.press) { shortcut([]) }
        case .shortcutBeforeTheRelease: person.before(.release) { shortcut([]) }
        case .shortcutDuringTheLastQuestion: person.duringTheLastQuestion { shortcut([]) }
        case .shortcutWithCapsLock:
            person.duringTheLastQuestion {
                listener.modifier(capsLock, to: .maskAlphaShift)
                shortcut(.maskAlphaShift)
            }
        case .digitWithCapsLock:
            person.duringTheLastQuestion {
                listener.modifier(capsLock, to: .maskAlphaShift)
                delivered.append(listener.key(one, with: .maskAlphaShift))
            }
        }
        let point = try person.pickButton()
        // A digit types something, so Quick Mode keeps it.
        #expect(delivered.values == [key == .digitWithCapsLock ? [false, false] : [true, true]])
        let expected: [PointerEffectPrimitive] = switch key {
        case .shortcutBeforeTheMove: []
        case _ where key.clicks: .click(at: point)
        default: [.move(to: point)]
        }
        #expect(person.stage.pointer.primitives == expected)
        person.stage.expectAtRest()
        let notices = key.clicks ? [] : [ClosingReason.clickCancelledByKey.words]
        #expect(person.notices == notices)
        try await person.tryAgain()
        #expect(person.notices == notices, "the second click is complete")
    }
}

/// Passes everything on, and remembers what the searches have found.
private final class RecordedQuickMode: RuntimeQuickModeProviding, Sendable {
    let searches = Collector<RuntimeQuickModeDiscovery>()
    private let provider: MacQuickModeProvider

    init(_ provider: MacQuickModeProvider) { self.provider = provider }

    func discover(
        sessionGeneration: UInt64, scope: DesktopRect, area: DesktopRect?,
        completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void
    ) {
        provider.discover(sessionGeneration: sessionGeneration, scope: scope, area: area) { [searches] in
            completion($0)
            searches.append($0)
        }
    }

    func checks(for hint: QuickModeHint) -> TargetChecks { provider.checks(for: hint) }
    func cancel(sessionGeneration: UInt64) { provider.cancel(sessionGeneration: sessionGeneration) }
}
