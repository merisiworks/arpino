import Foundation

/// What can have moved the page in front, and when. The keyboard listener notes it. `ControlSearcher` looks for
/// controls only while the page is still, and it allows a click only if nothing has moved since its last look.
///
/// An app goes on moving its page after the event that asked for it. After a key, Safari does that for up to 0.27 s.
/// After a step of the mouse wheel, Firefox glides on for 0.23 s, and Chrome tells the last places of its controls only
/// after up to 0.33 s. So a page is **still** when nothing has moved it for `pause`.
public final class PageMotion: @unchecked Sendable {
    static let pause: UInt64 = 350_000_000
    /// How long a press counts whose release has not come. A page can move as long as its key is held, and macOS sends
    /// the first repeat only after half a second.
    static let held: UInt64 = 600_000_000
    /// A search waits no longer than this. Then it reads the page as it is.
    static let longestWait: UInt64 = 2_000_000_000

    private let lock = NSLock()
    private let now: @Sendable () -> UInt64
    private var movesUntil: UInt64 = 0
    /// The same for the keys that move nothing if a text field has the keyboard, because they write there.
    private var keysMoveUntil: UInt64 = 0
    /// The key that the app got last, until its release.
    private var heldKey: (code: Int64, writes: Bool)?
    /// Counts the movements.
    private var movements: UInt64 = 0

    public init(now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.now = now
    }

    // MARK: What the listener notes

    /// The page scrolls, or nobody sees whether it does.
    func noteMove() {
        let end = now().later(by: Self.pause)
        // A key that is held can go on for longer.
        lock.withLock { moveLocked(until: max(end, movesUntil)) }
    }

    /// The app in front got a key. False for the release of a key that is not the last one, or whose press did not
    /// count.
    ///
    /// - Parameter writes: Whether this key writes something in a text field. A shortcut and an arrow key do not.
    func noteKey(_ code: Int64, isDown: Bool, writes: Bool) -> Bool {
        let time = now()
        return lock.withLock {
            if isDown { heldKey = (code, writes) }
            guard let key = heldKey, key.code == code else { return false }
            if !isDown { heldKey = nil }
            let end = time.later(by: isDown ? Self.held : Self.pause)
            if key.writes { keysMoveUntil = end } else { moveLocked(until: end) }
            return true
        }
    }

    private func moveLocked(until end: UInt64) {
        movements &+= 1
        movesUntil = end
    }

    // MARK: What a search asks

    /// How long the page can still move, if nothing else happens. Nil if it is still.
    ///
    /// - Parameter keysWrite: Whether a text field has the keyboard.
    func rest(keysWrite: Bool) -> UInt64? {
        let time = now()
        let end = lock.withLock { keysWrite ? movesUntil : max(movesUntil, keysMoveUntil) }
        return end > time ? end - time : nil
    }

    /// Two equal revisions tell that nothing has moved the page in between.
    var revision: UInt64 { lock.withLock { movements } }

    /// Whether the page is still, and nothing has moved it since this revision.
    func isStill(since revision: UInt64) -> Bool {
        let time = now()
        return lock.withLock { movements == revision && movesUntil <= time }
    }

    /// Whether nothing has moved since this revision. It only takes a lock, so it can be asked right before a click.
    func isUnchanged(since revision: UInt64) -> Bool { lock.withLock { movements == revision } }
}
