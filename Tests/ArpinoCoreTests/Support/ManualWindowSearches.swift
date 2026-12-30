import Testing
@testable import ArpinoCore

/// The searches for the front window. Each one waits for the test.
final class ManualWindowSearches: RuntimeFrontWindowProviding, Sendable {
    final class Search: RuntimeCancellation {
        let displays: DisplaySnapshot
        /// How long the search may take.
        let time: Duration
        private let invalidated: @Sendable () -> Void
        private let completion: @Sendable (WindowSearchResult) -> Void
        private let desk: AnswerDesk
        private let state = Locked((isCancelled: false, isAnswered: false))

        fileprivate init(
            displays: DisplaySnapshot, time: Duration, invalidated: @escaping @Sendable () -> Void,
            completion: @escaping @Sendable (WindowSearchResult) -> Void, desk: AnswerDesk
        ) {
            self.displays = displays
            self.time = time
            self.invalidated = invalidated
            self.completion = completion
            self.desk = desk
        }

        var isCancelled: Bool { state.value.isCancelled }
        /// It still waits for an answer.
        var isRunning: Bool { !state.value.isCancelled && !state.value.isAnswered }
        func cancel() { state.update { $0.isCancelled = true } }

        /// Ends the search with a window on the first display, half as wide and half as high, or with another one. It
        /// also works after the runtime has cancelled the search, because a real answer can be on its way at that
        /// moment.
        @discardableResult
        func find(_ window: ManualWindow? = nil) -> ManualWindow {
            let window = window ?? ManualWindow(on: displays)
            window.stand(at: desk)
            end(with: .success(window))
            return window
        }

        func fail(_ reason: RuntimeWindowFailure = .unavailable) { end(with: .failure(reason)) }

        private func end(with result: WindowSearchResult) {
            state.update { $0.isAnswered = true }
            completion(result)
        }

        /// macOS reports that the window has moved, changed or closed, or that another one is in front.
        func reportChange() { invalidated() }
    }

    private let desk: AnswerDesk
    private let searches = Locked<[Search]>([])

    init(at desk: AnswerDesk) { self.desk = desk }

    /// All searches so far, in order.
    var all: [Search] { searches.value }

    /// The newest search. The test fails if there is none.
    func latest(sourceLocation: SourceLocation = #_sourceLocation) throws -> Search {
        try #require(all.last, "no window is searched", sourceLocation: sourceLocation)
    }

    func acquire(
        in displays: DisplaySnapshot, within nanoseconds: UInt64, invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (WindowSearchResult) -> Void
    ) -> any RuntimeCancellation {
        let search = Search(
            displays: displays, time: .nanoseconds(nanoseconds), invalidated: invalidated, completion: completion,
            desk: desk)
        searches.append(search)
        return search
    }
}

/// A front window. The test says when it changes. It is on top wherever the runtime asks, unless the test holds the
/// answers.
final class ManualWindow: RuntimeWindow, Sendable {
    static let frame = DesktopRect(x: 100, y: 100, width: 720, height: 450)

    let geometry: OverlayGeometry
    /// During the search, another window was in front, or this one was in another place.
    let isReplacement: Bool
    /// The runtime has asked whether the window is on top at a point, and has not got the answer yet.
    let duringLastLook = Hook()
    private let isOpen = Locked(true)
    private let desk = Locked(AnswerDesk())
    private let questions = Locked<[AnswerDesk.Question<Bool>]>([])
    private let points = Locked<[DesktopPoint]>([])
    private let holdsAnswers = Locked(false)

    init(
        frame: DesktopRect = ManualWindow.frame, on displays: DisplaySnapshot = .oneDisplay, isReplacement: Bool = false
    ) {
        self.isReplacement = isReplacement
        geometry = try! OverlayGeometry(window: 900, frame: frame, on: displays)
    }

    /// False once it has changed or the runtime has let it go.
    var isCurrent: Bool { isOpen.value }

    /// The window has changed, and nobody has told the runtime yet. See also `Search.reportChange()`.
    func change() { isOpen.value = false }
    func cancel() { isOpen.value = false }

    /// From now on, a question at this window holds up the stage of this desk.
    fileprivate func stand(at desk: AnswerDesk) { self.desk.value = desk }

    // MARK: Is it on top?

    /// Every point that the runtime has asked about, in order.
    var checkedPoints: [DesktopPoint] { points.value }

    func isOnTop(at point: DesktopPoint) -> Bool {
        points.append(point)
        duringLastLook.pass()
        guard holdsAnswers.value else { return true }
        let question = AnswerDesk.Question<Bool>()
        questions.append(question)
        return desk.value.ask(question, orAtTheEnd: false)
    }

    /// From now on, each question waits for the test.
    func holdAnswers() { holdsAnswers.value = true }
    /// A question waits for the test.
    var isAsked: Bool { !questions.value.isEmpty }

    /// Answers the oldest question: the window is on top there.
    func confirm() { answer(true) }

    /// Answers the oldest question: another window is on top there.
    func refuse() { answer(false) }

    private func answer(_ isOnTop: Bool) {
        guard let question = questions.update({ $0.isEmpty ? nil : $0.removeFirst() }) else { return }
        desk.value.answer(question, with: isOnTop)
    }
}
