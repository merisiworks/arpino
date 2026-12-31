import Foundation

/// Where the pointer is, in the compositor's logical units. Every answer is an
/// observation the compositor made after the question was asked here, never a
/// position remembered from before.
public protocol LinuxCursorSource: AnyObject, Sendable {
    /// Be ready to answer at once, or let that end soon.
    func setNeeded(_ needed: Bool)
    /// Asks once and waits up to `limit`. Nil when no answer came.
    func position(within limit: TimeInterval) -> (x: Int32, y: Int32)?
    /// Asks again and again until the answer is `x`, `y`, up to `limit`.
    /// Returns the last answer, whether or not it is that one.
    func position(reaching x: Int32, _ y: Int32, within limit: TimeInterval) -> (x: Int32, y: Int32)?
}

/// Numbered questions to the compositor, and what may count as an answer.
///
/// The link to the compositor carries one question at a time. It takes the
/// latest number (`take`), and the compositor sends that number back with the
/// position it then reads. An answer serves everyone who asked before that
/// number was taken, and nobody who asked later.
public final class LinuxCursorInquiry: @unchecked Sendable {
    private let changed = NSCondition()
    private var asked: UInt32 = 0
    private var taken: UInt32?
    private var answered: UInt32 = 0
    private var answer: (x: Int32, y: Int32)?
    private var isOver = false
    /// Asks in a row that got no answer at all.
    private var failures = 0
    /// Wakes the link after a new question. Called without the lock.
    private let onAsk: @Sendable () -> Void
    /// The compositor keeps failing to answer (true), or does again (false).
    /// Called without the lock.
    private let onTrouble: @Sendable (Bool) -> Void
    /// This many in a row are worth telling the person about.
    static let patience = 3

    public init(
        onAsk: @escaping @Sendable () -> Void, onTrouble: @escaping @Sendable (Bool) -> Void = { _ in }
    ) {
        self.onAsk = onAsk
        self.onTrouble = onTrouble
    }

    // MARK: Asking (any thread)

    public func ask(within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        let answer = ask(until: Date(timeIntervalSinceNow: limit))
        note(isAnswered: answer != nil)
        return answer
    }

    public func ask(reaching x: Int32, _ y: Int32, within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        let end = Date(timeIntervalSinceNow: limit)
        var last: (x: Int32, y: Int32)?
        while let answer = ask(until: end) {
            last = answer
            if answer.x == x, answer.y == y { break }
        }
        note(isAnswered: last != nil)
        return last
    }

    private func note(isAnswered: Bool) {
        let changes = changed.withLock { () -> Bool in
            guard !isOver else { return false }
            let before = failures
            failures = isAnswered ? 0 : failures + 1
            return isAnswered ? before >= Self.patience : failures == Self.patience
        }
        if changes { onTrouble(!isAnswered) }
    }

    private func ask(until end: Date) -> (x: Int32, y: Int32)? {
        guard end.timeIntervalSinceNow > 0 else { return nil }
        changed.lock()
        asked += 1
        let mine = asked
        changed.unlock()
        onAsk()
        changed.lock()
        defer { changed.unlock() }
        while answered < mine, !isOver, changed.wait(until: end) {}
        return answered >= mine ? answer : nil
    }

    // MARK: The link's side

    /// The number to put to the compositor now, or nil when nobody waits or a
    /// question is already out.
    public func take() -> UInt32? {
        changed.withLock {
            guard taken == nil, asked > answered, !isOver else { return nil }
            taken = asked
            return asked
        }
    }

    /// The compositor's answer. False for a number that is not out: such an
    /// answer is late, repeated or invented, and changes nothing.
    @discardableResult
    public func answer(_ number: UInt32, x: Int32, y: Int32) -> Bool {
        changed.withLock {
            guard let out = taken, out == number else { return false }
            taken = nil
            answered = number
            answer = (x, y)
            changed.broadcast()
            return true
        }
    }

    /// The compositor stopped answering (its script was unloaded, the link
    /// broke, or it was given up). A question that is out will be put again by a new
    /// link; an answer to it from the old one no longer counts.
    public func disconnected() {
        changed.withLock {
            if taken != nil { asked += 1 }
            taken = nil
            answer = nil
        }
    }

    /// Nobody will be answered any more.
    public func finish() {
        changed.withLock {
            isOver = true
            changed.broadcast()
        }
    }
}
