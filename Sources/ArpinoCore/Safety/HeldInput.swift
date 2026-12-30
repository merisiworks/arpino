import Foundation

// The held keys that an output depends on, and the last check of them.
//
// macOS can hide the release of a key, for example while a password field has the keyboard. So a key that moves the
// pointer or holds a button is read again and again. Once a read says that it is up, its press supports no output any
// more.
//
// A read shows only the keys of the keyboard itself. It cannot tell about a key that another program has sent, or has
// made from another key (`KeyEvent.canBeRead`). Such a press ends with its own key-up. If that program has ended before
// it could send the key-up, the press ends as soon as the person has used no key of the open mode for some time. While
// they do that, they are there and can let go. A key that repeats says nothing about another one, and neither does a
// key that means nothing in the open mode.

/// What a check of the held keys found. See `SafetyKernel.confirmHeldInput(for:)`.
enum HeldInputConfirmation: Equatable, Sendable {
    /// `heldContributions(for:)` now contains only keys that are down.
    case confirmed
    /// Key events came during every read, so no key is settled yet. The runtime moves nothing now and checks again
    /// soon.
    case deferred
    /// A key that holds a button is up, and its release never came. The kernel has failed open, and the runtime ends
    /// the session. A release that nobody saw makes no click and no drop.
    case endsSession
}

/// What the held keys ask for together.
struct HeldContributions: Equatable, Sendable {
    var directions: Set<Direction> = []
    var scrollDirections: Set<Direction> = []
    var speeds: Set<FreeModeSpeedModifier> = []
}

/// The key that an output needs to be held, because it holds the button.
///
/// With `mayBeUp`, a press that has just ended with its own key-up still counts. A click needs that, and so do the
/// pickup of an item and the step of an arrow key: whoever types fast has already said where the item goes.
enum HeldOwnerQuery: Equatable, Sendable {
    /// This press of a mouse-button key of Free Mode.
    case buttonKey(HeldPress, mayBeUp: Bool)
    /// The drag key, if the drag needs it held.
    case dragKey(DragKeyPress, mayBeUp: Bool)
}

enum HeldInputAuthorizationDecision {
    /// Every key is held. They are checked once more just before the output.
    case authorized(RuntimeHeldInputAuthorization)
    case notHeld
    /// The session has ended, so its keys mean nothing. The kernel refuses any output of it.
    case sessionInactive
}

/// The current presses, for checks that must not wait for the kernel's lock. The kernel publishes every change here.
///
/// It also remembers which presses were read as up. Every check notes that here at once, and every other check then
/// refuses the press too. Nothing clears the note, not even a later read, until the press ends.
///
/// The note has a time limit for keys that hold a button (`ownerReleaseGraceNanoseconds`). If the key-up arrives in
/// time, it still clicks or drops as usual. After the limit the press is over, and the key-up means nothing.
///
/// Its lock is never held while it calls anything else.
final class HeldPressLedger: @unchecked Sendable {
    /// `released` means ended by its own key-up in time, so a click may follow. `ended` is every other end.
    enum PressState { case live, suspended, released, ended }

    private let lock = NSLock()
    /// The number of the current press of each held key.
    private var current: [String: UInt64] = [:]
    /// The current presses that a read can tell about.
    private var readable: Set<HeldPress> = []
    /// When a key of the open mode last went down or up, whichever it was.
    private var lastChange: UInt64 = 0
    /// When each of the current presses last repeated.
    private var lastRepeats: [String: UInt64] = [:]
    /// The current presses that were read as up, and their time limits.
    private var cutoffs: [HeldPress: UInt64] = [:]
    /// The presses that ended with their own key-up in time, and whose clicks may still come.
    private var released: Set<HeldPress> = []

    func publish(_ presses: [String: UInt64]) {
        lock.withLock {
            current = presses
            readable = readable.filter { presses[$0.key] == $0.revision }
            lastRepeats = lastRepeats.filter { presses[$0.key] != nil }
            cutoffs = cutoffs.filter { presses[$0.key.key] == $0.key.revision }
        }
    }

    func state(_ press: HeldPress) -> PressState {
        lock.withLock {
            guard current[press.key] == press.revision else { return released.contains(press) ? .released : .ended }
            return cutoffs[press] == nil ? .live : .suspended
        }
    }

    func isLive(_ press: HeldPress) -> Bool { state(press) == .live }

    /// The kernel got this press's own key-up in time.
    func markReleased(_ press: HeldPress) {
        lock.withLock {
            guard current[press.key] != press.revision else { return }
            released.insert(press)
        }
    }

    /// The session changed, so no earlier release may click any more.
    func invalidateReleases() { lock.withLock { released.removeAll() } }

    /// This press has had its click. Clicks come in the order of their presses, so the older ones are done too.
    func forgetReleases(upTo press: HeldPress) {
        lock.withLock { released = released.filter { $0.revision > press.revision } }
    }

    /// The keyboard has shown this press, so a read can also find its end.
    func markReadable(_ press: HeldPress) { lock.withLock { _ = readable.insert(press) } }

    /// A key repeats, or a key of the open mode has gone down or up. If no output depends on a key, nothing is noted
    /// about its repeats.
    func note(_ event: KeyEvent, at time: UInt64) {
        lock.withLock {
            if event.isRepeat {
                if current[event.physicalKey] != nil { lastRepeats[event.physicalKey] = time }
            } else {
                lastRepeats[event.physicalKey] = nil
                lastChange = time
            }
        }
    }

    /// This press was read as up. `time` is the kernel's clock just after the read. The earliest read counts.
    ///
    /// For a press that no read can tell about, only the time since the last sign of it counts.
    func suspend(_ press: HeldPress, at time: UInt64) {
        let cutoff = time.later(by: SafetyKernel.ownerReleaseGraceNanoseconds)
        lock.withLock {
            let lastSign = max(lastChange, lastRepeats[press.key] ?? 0)
            guard current[press.key] == press.revision,
                  readable.contains(press) || time >= lastSign.later(by: SafetyKernel.longestSilenceNanoseconds)
            else { return }
            if let recorded = cutoffs[press], recorded <= cutoff { return }
            cutoffs[press] = cutoff
        }
    }

    /// The time limit of this press, if it was read as up.
    func cutoff(_ press: HeldPress) -> UInt64? { lock.withLock { cutoffs[press] } }
}

/// The presses that one output depends on. The kernel names them when the runtime prepares the output, and checks them
/// again just before it posts. The answer can only refuse.
struct RuntimeHeldInputAuthorization: @unchecked Sendable {
    /// The key that holds the button, and whether its press still counts after its own key-up.
    let owner: HeldPress?
    let ownerMayBeUp: Bool
    /// The keys that move or scroll.
    let motion: [HeldPress]
    /// The number of the latest input at that time.
    let routedAt: UInt64

    let ledger: HeldPressLedger
    let keyIsDown: (@Sendable (String) -> Bool)?
    let now: () -> UInt64

    /// Reads each key once. This can block, so it runs before the quick checks. It refuses nothing itself. A key that
    /// is up is noted in the ledger at once, so every other output of that press is refused too.
    func probe() {
        guard let keyIsDown else { return }
        for press in (owner.map { [$0] } ?? []) + motion where !keyIsDown(press.key) {
            ledger.suspend(press, at: now())
        }
    }

    /// Whether every press still stands. This blocks on nothing.
    func admits() -> Bool {
        if let owner {
            // A click follows only its own key-up in time. If that came too late, or if the press ended in another way,
            // there is no click. A click that is missing is better than one that the person took back.
            let ownerStands = switch ledger.state(owner) {
            case .live: true
            case .released: ownerMayBeUp
            case .suspended, .ended: false
            }
            guard ownerStands else { return false }
        }
        return motion.allSatisfy(ledger.isLive)
    }

    /// Whether the key that holds the button was read as up, and its press can still count. After a very short tap, the
    /// key is up already, and its key-up arrives a moment later.
    var ownerReleaseMayFollow: Bool {
        guard let owner, ownerMayBeUp else { return false }
        return switch ledger.state(owner) {
        case .suspended, .released: true
        case .live, .ended: false
        }
    }
}
