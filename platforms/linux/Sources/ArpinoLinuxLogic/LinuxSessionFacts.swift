import ArpinoWindowsLogic

/// Login session, screen lock and power facts, reduced to the events the
/// shared lifecycle policy decides on. One fact is enough to stop Arpino. Only
/// a state that was read whole can let it act again.
public struct LinuxSessionFacts: Equatable, Sendable {
    /// Why Arpino must not act. The values are those of `ArpinoBlocked`.
    public struct Blockers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// logind's LockedHint for this session.
        public static let lockedHint = Blockers(rawValue: 1)
        /// org.freedesktop.ScreenSaver says the lock screen is up.
        public static let screenSaver = Blockers(rawValue: 2)
        /// logind: this session is not the one on screen.
        public static let inactive = Blockers(rawValue: 4)
        public static let sleeping = Blockers(rawValue: 8)
        /// The state could not be read. That counts as locked.
        public static let unknown = Blockers(rawValue: 16)
    }

    private var blockers: Blockers = []
    /// From the word that the machine goes to sleep until the word that it is
    /// awake. What is read in between may be true, but never ends the sleep.
    public private(set) var isAsleep = false
    /// All that was read last lets Arpino act, and still nobody has said that the
    /// sleep is over. That happens when the login service starts anew during
    /// one. Only the person can tell then.
    public private(set) var isWaitingForWake = false

    public init() {}

    private var isLocked: Bool { !blockers.isDisjoint(with: [.lockedHint, .screenSaver, .unknown]) }
    /// The person can see and use the desktop.
    public var isUsable: Bool { blockers.isEmpty }

    /// Something that stops Arpino, told before anything else was asked.
    public mutating func block(_ blocker: Blockers) -> [WindowsSystemEvent] {
        if blocker.contains(.sleeping) { isAsleep = true }
        isWaitingForWake = false
        return become(blockers.union(blocker))
    }

    /// The machine said that it is awake, or the person did. Whether the person can use the
    /// desktop is for the next whole reading to tell.
    public mutating func awake() { (isAsleep, isWaitingForWake) = (false, false) }

    /// Everything, read afresh.
    public mutating func replace(with read: Blockers) -> [WindowsSystemEvent] {
        isWaitingForWake = isAsleep && read.isEmpty
        return become(read)
    }

    private mutating func become(_ read: Blockers) -> [WindowsSystemEvent] {
        let before = self, new = isAsleep ? read.union(.sleeping) : read
        blockers = new
        var events: [WindowsSystemEvent] = []
        if isLocked != before.isLocked { events.append(isLocked ? .sessionLocked : .sessionUnlocked) }
        if new.contains(.inactive) != before.blockers.contains(.inactive) {
            events.append(new.contains(.inactive) ? .consoleDisconnected : .consoleConnected)
        }
        if new.contains(.sleeping) != before.blockers.contains(.sleeping) {
            events.append(new.contains(.sleeping) ? .suspending : .resumed)
        }
        return events
    }
}
