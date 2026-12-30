import Foundation
@testable import ArpinoCore

/// Where the code under test waits for an answer of the test, as it waits for macOS or for another app. The stage has
/// one desk, so it knows when nothing goes on before the test has answered.
final class AnswerDesk: @unchecked Sendable {
    final class Question<Answer: Sendable>: @unchecked Sendable {
        fileprivate var answer: Answer?
    }

    private let condition = NSCondition()
    private var openQuestions = 0
    private var isClosed = false

    /// Stops this thread until the test has answered. At the end of the test, everybody goes on with `last`.
    func ask<Answer>(_ question: Question<Answer>, orAtTheEnd last: Answer) -> Answer {
        condition.withLock {
            openQuestions += 1
            condition.broadcast()
            while question.answer == nil, !isClosed { condition.wait() }
            return question.answer ?? last
        }
    }

    /// From here on the question is not open any more, although its thread still has to wake up. Only the first answer
    /// counts.
    func answer<Answer>(_ question: Question<Answer>, with answer: Answer) {
        condition.withLock {
            guard question.answer == nil else { return }
            question.answer = answer
            openQuestions -= 1
            condition.broadcast()
        }
    }

    /// Waits until this queue has done all that it has to do now. False if a question to the test holds it up.
    func drain(_ queue: DispatchQueue) -> Bool {
        let isDone = Locked(false)
        queue.async { [self] in
            condition.withLock {
                isDone.value = true
                condition.broadcast()
            }
        }
        return condition.withLock {
            while !isDone.value, openQuestions == 0 { condition.wait() }
            return isDone.value
        }
    }

    func close() {
        condition.withLock {
            isClosed = true
            condition.broadcast()
        }
    }
}

/// The looks of a provider at its controls, right before the pointer acts on them.
///
/// The look before the pointer moves waits for the test. The one before the button goes down comes a moment later, and
/// it gets what the test has said then, unless the test holds it up too.
final class ManualLooks<Control: Sendable>: Sendable {
    /// A look that waits for the test.
    struct Check: Sendable {
        let control: Control
        let moment: TargetChecks.Moment
        fileprivate let question = AnswerDesk.Question<Outcome>()
        fileprivate let desk: AnswerDesk

        /// The control is still there. `isStillThere` answers the look before the press, and it is asked right before
        /// each event, too.
        func confirm(isStillThere: @escaping @Sendable () -> Bool = { true }) {
            desk.answer(question, with: .isThere(isStillThere))
        }

        /// The control is not there, or the app does not say it.
        func end(_ answer: TargetChecks.Answer) { desk.answer(question, with: .ends(answer)) }
    }

    fileprivate enum Outcome: Sendable {
        case isThere(@Sendable () -> Bool)
        case ends(TargetChecks.Answer)
    }

    private let desk: AnswerDesk
    private let asked = Locked<[Check]>([])
    private let all = Locked<[(moment: TargetChecks.Moment, place: DesktopPoint)]>([])
    private let holdsLastLooks = Locked(false)
    /// A look right before a press has begun, and its answer is not there yet.
    let beforeThePress = Hook()

    init(at desk: AnswerDesk) { self.desk = desk }

    /// From now on, the look right before a press waits for the test, too.
    func holdLastLooks() { holdsLastLooks.value = true }

    /// The looks that have waited for the test, in order.
    var checks: [Check] { asked.value }
    /// Every look, in order.
    var moments: [TargetChecks.Moment] { all.value.map(\.moment) }
    /// The places that they were about.
    var places: [DesktopPoint] { all.value.map(\.place) }

    func checks(for control: Control) -> TargetChecks {
        let isStillThere = Locked<@Sendable () -> Bool>({ true })
        return TargetChecks(look: { [self] moment, place in
            all.append((moment, place))
            if moment == .beforeThePress {
                beforeThePress.pass()
                guard holdsLastLooks.value else { return isStillThere.value() ? .isThere : .hasChanged }
            }
            let check = Check(control: control, moment: moment, desk: desk)
            asked.append(check)
            switch desk.ask(check.question, orAtTheEnd: .ends(.unknown)) {
            case .ends(let answer): return answer
            case .isThere(let answer):
                isStillThere.value = answer
                return .isThere
            }
        }, isCurrent: { isStillThere.value() })
    }
}
