import ArpinoWindowsLogic
import Foundation

/// What the input thread does each time it wakes: read, put in order, decide.
///
/// Keys are decided on strictly in the order they and everything on the mice
/// happened. Each device has a queue of its own in the kernel, so while a tap
/// may be in progress nothing is decided until every device has been read at a
/// moment that is later than it.
///
/// This is also the one place that decides whether a tap stood alone. It did
/// only if from its press to its release nothing at all is known to have
/// happened elsewhere (not even the same key on another keyboard), and nothing
/// can have been missed: no two events at the same moment or in the wrong order,
/// no events dropped, no device opened or closed since or out of reach, and
/// neither the press nor the release read late.
public final class LinuxInputRounds {
    public let queue: LinuxEventQueue
    public let table: LinuxDeviceTable
    public private(set) var engine: LinuxInputEngine!
    /// A physical press can dismiss a selection even after the opening tap
    /// has finished. No motion events are requested from the kernel.
    public var isWatchingPointers: Bool {
        followingGesture || engine?.followingShortcut == true || engine?.custody.hasGrab == true
    }
    private var followingGesture = false
    /// Keyboards that sent a mouse button.
    public private(set) var mice: Set<LinuxDeviceID> = []
    /// How long after the key release that asked for a session the keyboards
    /// were Arpino's alone, for the self-test.
    public private(set) var takeDelays: [UInt64] = []

    /// The kernel gives an event its time just before it hands it out.
    public static var settling: UInt64 { 200_000 }
    /// A decision this long after its event comes too late for a tap.
    public static var tapLimit: UInt64 { 40_000_000 }

    private let now: () -> UInt64
    private var horizon: UInt64 = 0
    /// The event being decided on, or the last one. What the mice did before
    /// the one that starts a tap does not matter.
    private var decidingSince: UInt64, watchingSince: UInt64
    /// The latest moment of anything decided on so far.
    private var decidedUntil: UInt64 = 0
    /// The key being decided on, and the one whose tap is being watched.
    private var decidingKey: Key?, watchedKey: Key?
    private struct Key: Equatable { var device: LinuxDeviceID, code: UInt16 }

    /// - Parameter makeEngine: gets what the engine is to call to start and
    ///   stop watching the mice.
    public init(
        queue: LinuxEventQueue, table: LinuxDeviceTable, now: @escaping () -> UInt64,
        makeEngine: (@escaping (Bool) -> Void) -> LinuxInputEngine
    ) {
        (self.queue, self.table) = (queue, table)
        self.now = now
        (decidingSince, watchingSince) = (now(), now())
        engine = makeEngine { [unowned self] watch in
            if watch, !followingGesture {
                // The mice are read before the next key is decided on.
                if !isWatchingPointers { watchingSince = decidingSince }
                (watchedKey, horizon) = (decidingKey, 0)
            }
            followingGesture = watch
        }
    }

    /// How long until a round is due although nothing more happens: something
    /// was read but not decided on, or a device has to be tried again. Or nil.
    public var nextRound: UInt64? {
        let decision = queue.oldest.map { time -> UInt64 in
            let ready = time + (isWatchingPointers ? Self.settling : 0) + 1_000, now = now()
            return ready > now ? ready - now : 0
        }
        return [decision, table.nextLook].compactMap { $0 }.min()
    }

    /// Opens what was plugged in and closes what is gone.
    public func lookAround() -> LinuxInputOutcome { table.look(for: self, now: now()) }

    /// What the mice did up to now is not known for certain: events were lost,
    /// or one came or went. No tap that began before counts. Which buttons are
    /// down is asked anew, for the release of one may be what was lost.
    public func startAfresh() {
        queue.forgetPointers()
        engine.restartGestures()
        engine.seeAnew()
    }

    /// One round. Something may be left for the next, see `nextRound`.
    /// - Parameters:
    ///   - held: what is down now on a keyboard whose events were lost.
    ///   - beforeEach: false ends the round.
    public func round(
        held: (LinuxDeviceID) -> Set<UInt16>?, beforeEach: () -> Bool = { true }
    ) -> LinuxInputOutcome {
        horizon = now() - (isWatchingPointers ? Self.settling : 0)
        // Before anything is decided, and after the moment up to which it is.
        var outcome = lookAround()
        if outcome == .running {
            for device in engine.custody.devices { queue.drain(device) }
            if isWatchingPointers {
                // While nobody reads the mice the kernel drops events all the
                // time. That matters only to a tap that began before the last.
                if queue.readPointers(since: watchingSince) >= watchingSince {
                    engine.pointerEventsLost()
                    startAfresh()
                }
            }
        }
        while outcome == .running, queue.loss == nil, beforeEach(), let entry = queue.next(before: horizon) {
            let isDoubtful = entry.time <= decidedUntil || entry.time == queue.oldest
                || entry.time <= engine.seesAllSince || now() > entry.time + Self.tapLimit
                // What a mouse did later matters as well: a button that comes
                // up there was down all the while, and by the time Arpino asked
                // what is held it was up.
                || queue.hasPointers
            decidingSince = entry.time
            decidedUntil = max(decidedUntil, entry.time)
            decidingKey = if case .key(let event) = entry.item { Key(device: event.device, code: event.code) } else { nil }
            // Before, for a tap that would end here; after, for one that began.
            if isDoubtful || decidingKey != watchedKey { engine.cancelTap() }
            switch entry.item {
            case .key(let event):
                if event.value == 1, LinuxKeyTable.isButton(event.code) { mice.insert(event.device) }
                let hadGrab = engine.custody.hasGrab, wasWatching = isWatchingPointers
                outcome = engine.handle(event, shortcutEligible: !isDoubtful)
                if !wasWatching, isWatchingPointers {
                    // An activation chord can start a session without a tap.
                    // Ignore any mouse history from before that chord.
                    (watchingSince, horizon) = (decidingSince, 0)
                }
                if !hadGrab, let delay = engine.tookAfter { takeDelays = takeDelays.suffix(63) + [delay] }
            case .pointer(let kind): engine.handlePointer(kind, at: entry.time)
            }
            if isDoubtful, outcome == .running { engine.cancelTap() }
        }
        // Nothing that was read before the loss is decided on any more.
        if let loss = queue.loss, outcome == .running {
            outcome = engine.lost(loss.device, held: loss.end == .gone ? nil : held(loss.device))
        }
        if outcome != .running { queue.forget() }
        return outcome
    }
}
