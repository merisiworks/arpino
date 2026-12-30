import ApplicationServices

@testable import ArpinoCore
@testable import ArpinoMac

// The searches of Arpino, over the fake app in `FakeTargetApp`.

/// The display of the fake app. It is as large as the window of most tests.
let quickScope = DesktopRect(x: 100, y: 100, width: 1_600, height: 1_000)

extension FakeTargetApp {
    /// The questions of a search that begins now.
    func questions(
        for time: UInt64 = ControlSearch.longestSearch, ownWindows: [DesktopRect] = [],
        isWanted: @escaping @Sendable () -> Bool = { true }
    ) -> AppQuestions {
        let clock = clock
        return AppQuestions(
            reads: self, now: { clock.value }, pause: { clock.advance(by: $0) }, isWanted: isWanted,
            end: clock.value + time, ownWindows: ownWindows)
    }

    func search(
        for goal: SearchGoal, waitsForPage: Bool = true, asksChromiumApps: Bool = true,
        isWanted: @escaping @Sendable () -> Bool = { true }
    ) throws(SearchFailure) -> (found: FoundControls, missesPage: Bool) {
        try ControlSearch(for: goal, questions(isWanted: isWanted), asksChromiumApps: asksChromiumApps)
            .run(waitsForPage: { _ in waitsForPage })
    }

    /// The controls that get a label in Quick Mode.
    func labels(
        in area: DesktopRect = quickScope, display: DesktopRect = quickScope,
        isWanted: @escaping @Sendable () -> Bool = { true }
    ) throws(SearchFailure) -> FoundControls {
        try search(for: .labels(display: display, area: area), isWanted: isWanted).found
    }

    /// The controls that guided selection offers in this area.
    func suggestions(
        _ kind: GuidedTargetQueryKind = .automatic, at anchor: DesktopPoint, in area: DesktopRect
    ) throws(SearchFailure) -> FoundControls {
        try search(for: .suggestions(GuidedTargetQuery(attempt: 1, kind: kind, anchor: anchor, area: area))).found
    }

    /// What the last look at a control finds. Nil if the search has not found the control. The pointer goes to the
    /// point that the search has found, or to another place.
    func look(
        at number: Int, in found: FoundControls, _ moment: TargetChecks.Moment = .beforeThePress,
        place: DesktopPoint? = nil
    ) -> TargetChecks.Answer? {
        guard let control = found.control(number) else { return nil }
        let clock = clock, motion = PageMotion(now: { clock.value })
        let look = ControlLook(
            at: control, in: found, pageMotion: motion, since: motion.revision,
            now: { clock.value }, questions: {
                var questions = self.questions(for: ControlLook.longestLook)
                questions.longestWait = .max
                return questions
            })
        return look.look(moment, at: place ?? control.points[0])
    }

    /// How many nanoseconds the search takes.
    func time(of search: () throws -> Void) rethrows -> UInt64 {
        let start = clock.value
        try search()
        return clock.value - start
    }
}

extension FoundControls {
    /// The numbers of the elements, in the order of the labels.
    var numbers: [Int] { controls.map { FakeTargetApp.number($0.element) } }

    func control(_ number: Int) -> FoundControl? { controls.first { FakeTargetApp.number($0.element) == number } }

    /// Where a click on the element goes.
    func point(of number: Int) -> DesktopPoint? { control(number)?.points[0] }
}

extension ControlSearcher {
    /// The searcher of a provider, with this app in front.
    @MainActor
    convenience init(
        _ app: FakeTargetApp, pageMotion: PageMotion = PageMotion(),
        asksChromiumApps: @escaping @MainActor () -> Bool = { true },
        ownWindows: @escaping @Sendable (UInt64) -> [DesktopRect]? = { _ in [] },
        sleep: (@Sendable (UInt64) async -> Void)? = nil
    ) {
        let clock = app.clock
        self.init(
            pageMotion: pageMotion, reads: app, asksChromiumApps: asksChromiumApps, ownWindows: ownWindows,
            now: { clock.value }, pause: { clock.advance(by: $0) }, sleep: sleep ?? { clock.advance(by: $0) })
    }
}
