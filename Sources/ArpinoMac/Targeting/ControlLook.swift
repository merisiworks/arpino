import ApplicationServices
import ArpinoCore
import Foundation

/// Asks about one control again, right before the pointer acts on it.
///
/// Seconds can pass between a label and the click. Meanwhile a list can scroll, a dialog can open or a button can
/// become another one. So the app is asked again. Mostly it is asked only about this one control, and that takes about
/// ten messages, however large the window is. But if Chromium does not tell what is on top, the look reads everything
/// that is in view in the page, see `ChromiumLastLook`.
///
/// This has a copy of what the search has found. So it still works when the search has ended.
final class ControlLook: @unchecked Sendable {
    /// How long a look may take. An app usually answers in a few milliseconds, and Chrome in 40 to 400 milliseconds. A
    /// Mac that is short of time needs longer, and the person rather waits for the click than loses it.
    static let longestLook: UInt64 = 500_000_000
    /// How long an answer counts. What an app says is true for a moment only. When the button goes down, nothing that
    /// has told what is on top there is older.
    static let lifetime: UInt64 = 150_000_000

    private let control: FoundControl
    private let window: FrontWindow
    private let readsStyles: Bool
    /// See `ChromiumLastLook`.
    private let known: [AXUIElement: ElementFacts]
    private let pageMotion: PageMotion
    /// The movements of the page when the search began to read it. After one more, a list can show something else in
    /// the same row, also when the page is still again.
    private let page: UInt64
    private let now: @Sendable () -> UInt64
    /// New questions, with the time for one look. Nil if the main thread is too busy to say where the windows of Arpino
    /// are.
    private let questions: @Sendable () -> AppQuestions?

    private let lock = NSLock()
    /// The time from which the last look counts, if it was a yes.
    private var lastYes: UInt64?

    /// - Parameter page: The revision of the page motion when the search began to read the page.
    init(
        at control: FoundControl, in found: FoundControls, pageMotion: PageMotion, since page: UInt64,
        now: @escaping @Sendable () -> UInt64, questions: @escaping @Sendable () -> AppQuestions?
    ) {
        self.control = control
        window = found.window
        readsStyles = found.readsStyles
        known = found.pageContent
        self.pageMotion = pageMotion
        self.page = page
        self.now = now
        self.questions = questions
    }

    /// - Parameter place: Where the pointer goes or where the button goes down. That can be a little beside the point
    ///   that the search has found.
    func look(_ moment: TargetChecks.Moment, at place: DesktopPoint) -> TargetChecks.Answer {
        lock.withLock { lastYes = nil }
        guard pageMotion.isStill(since: page) else { return .hasChanged }
        guard let questions = questions() else { return .unknown }
        while questions.isRunning {
            guard let time = timeOfAnswer(moment, at: place, questions) else {
                return questions.isRunning ? .hasChanged : .unknown
            }
            if now() - time < Self.lifetime {
                lock.withLock { lastYes = time }
                return .isThere
            }
            // Before the press, a page in Chromium can still answer the questions of this look. Nobody could tell that
            // from an answer to the next one.
            guard moment == .beforeTheMove || !(control.isInPage && control.facts.isFromChromium) else { break }
            // The app was too slow. Often it was busy only for this moment, so it is asked again.
        }
        return .unknown
    }

    /// Whether the last look still holds.
    var isCurrent: Bool {
        guard let time = lock.withLock({ lastYes }) else { return false }
        return pageMotion.isUnchanged(since: page) && now() - time < Self.lifetime
    }

    /// Nil if anything is different from what the search has found, or if the time is over.
    private func timeOfAnswer(
        _ moment: TargetChecks.Moment, at place: DesktopPoint, _ questions: AppQuestions
    ) -> UInt64? {
        guard questions.frontWindow() == window, questions.isInApp(of: window, control.element) else { return nil }
        switch moment {
        case .beforeTheMove:
            guard hasSameName(questions) else { return nil }
            let time = questions.now()
            return hasSameFacts(moment, at: place, questions) ? time : nil
        case .beforeThePress:
            // The name does not count here. The pointer is over the control now, and some buttons then show another
            // word, such as "Unfollow" in place of "Following".
            return ControlHitTest(questions: questions, window: window, readsStyles: readsStyles)
                .timeOfHit(on: control, at: place, known: known) {
                    hasSameFacts(moment, at: place, questions)
                }
        }
    }

    private func hasSameName(_ questions: AppQuestions) -> Bool {
        control.name.map { questions.name(of: control) == .name($0) } ?? true
    }

    private func hasSameFacts(
        _ moment: TargetChecks.Moment, at place: DesktopPoint, _ questions: AppQuestions
    ) -> Bool {
        guard let facts = questions.ask(control.element, questions.reads.facts), facts.role == control.facts.role,
              facts.subrole == control.facts.subrole, facts.isEnabled == control.facts.isEnabled,
              takesClick(facts, questions) else { return false }
        guard moment == .beforeThePress else { return facts.frame == control.facts.frame }
        // Some controls also become larger under the pointer. The click must still go into them.
        guard facts.frame?.contains(place) == true else { return false }
        // On the knob of a slider, a click changes nothing. Beside it, a click would set another value. But the pointer
        // can go there.
        return !control.isOnKnob || questions.knob(of: control.element, facts)?.contains(place) == true
    }

    /// The role of a button tells that it takes a click. An item, for example a row, must say so again. It can also
    /// have moved into another list.
    private func takesClick(_ facts: ElementFacts, _ questions: AppQuestions) -> Bool {
        var isEntry: Bool { questions.isEntryOfCollection(control.element, facts) }
        guard facts.isUsable(
            in: facts.parent.flatMap { questions.ask($0, questions.reads.facts) }, isInCollection: isEntry)
        else { return false }
        guard TargetControlRole(accessibilityRole: facts.role) == nil else { return true }
        guard control.isInPage else { return questions.reactsToClick(control.element) == true || isEntry }
        // A text is an item only as an option of a list box.
        return facts.role == kAXStaticTextRole
            || questions.takesClickInPage(control.element, facts, readsStyles: readsStyles) == true
    }
}
