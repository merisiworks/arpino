import ApplicationServices
import ArpinoCore

/// Asks other apps, one question after the other.
///
/// Every question is a message, and this thread waits for the answer. An app that is busy or hangs would hold it for a
/// long time. So each message has a time limit, and no message is sent when the time is over or when nobody waits for
/// the answer anymore.
struct AppQuestions {
    /// An element, and what its app says about it.
    typealias Place = (element: AXUIElement, facts: ElementFacts)

    let reads: any AccessibilityReading
    let now: @Sendable () -> UInt64
    /// Lets this many nanoseconds pass.
    let pause: @Sendable (UInt64) -> Void
    /// Whether somebody still waits for the answers.
    let isWanted: @Sendable () -> Bool
    /// When the time is over.
    var end: UInt64
    /// The longest wait for one answer.
    var longestWait: UInt64 = 250_000_000
    /// The windows of Arpino itself that take clicks.
    var ownWindows: [DesktopRect] = []

    var isRunning: Bool { isWanted() && now() < end }

    /// In nanoseconds. Zero if the time is over.
    var timeLeft: UInt64 {
        let time = now()
        return time < end ? end - time : 0
    }

    /// Nil also if there was no time left for the question.
    func ask<Answer>(
        _ element: AXUIElement, waiting longest: UInt64? = nil, _ question: (AXUIElement) -> Answer?
    ) -> Answer? {
        guard let time = timeForAQuestion(longest) else { return nil }
        reads.setTimeout(time, for: element)
        return question(element)
    }

    /// The app that gets the keys.
    func focusedApplication() -> AXUIElement? { timeForAQuestion(.max).flatMap(reads.focusedApplication) }

    /// What gets a click at the point, in whatever app. Nil if there is nothing, or if the app gives no answer.
    func element(at point: DesktopPoint) -> AXUIElement? { element(at: point, isOwn: isInOwnWindow(point)) }

    func element(at point: DesktopPoint, isOwn: Bool) -> AXUIElement? {
        guard case .element(let element) = hit(at: point, isOwn: isOwn) else { return nil }
        return element
    }

    /// Whether the app answers that it has nothing at the point.
    func hasNothing(at point: DesktopPoint) -> Bool {
        if case .nothing = hit(at: point, isOwn: isInOwnWindow(point)) { true } else { false }
    }

    private func hit(at point: DesktopPoint, isOwn: Bool) -> Hit? {
        timeForAQuestion().flatMap { reads.hit(at: point, isOwn: isOwn, waiting: $0) }
    }

    private func isInOwnWindow(_ point: DesktopPoint) -> Bool { ownWindows.contains { $0.contains(point) } }

    /// This element, then the one around it, and so on, up to the app. A page can be hundreds of levels deep. So the
    /// limit is only for a circle in the tree.
    ///
    /// - Parameter facts: What is known about the element already.
    func wayUp(from element: AXUIElement, _ facts: ElementFacts? = nil) -> some Sequence<Place> {
        sequence(state: (next: element as AXUIElement?, known: facts)) { state -> Place? in
            guard let element = state.next, let facts = state.known ?? ask(element, reads.facts) else { return nil }
            state = (facts.parent, nil)
            return (element, facts)
        }.prefix(1_000)
    }

    /// The same questions with less time.
    func ending(by time: UInt64) -> Self {
        var questions = self
        questions.end = min(end, time)
        return questions
    }

    /// The elements in an element. Of a table, these are only its header and the rows in view.
    func children(
        of element: AXUIElement, _ role: String, waiting longest: UInt64? = nil
    ) -> [AXUIElement]? {
        if [kAXTableRole, kAXOutlineRole].contains(role),
           let rows = ask(element, waiting: longest, reads.visibleRows), !rows.isEmpty { return rows }
        return ask(element, waiting: longest, reads.children)
    }

    /// In seconds. Nil if the time is over, or if nobody waits anymore.
    private func timeForAQuestion(_ longest: UInt64? = nil) -> Float? {
        let time = now()
        guard isWanted(), time < end else { return nil }
        return Float(Double(min(longest ?? longestWait, end - time)) / 1_000_000_000)
    }
}
