/// The input devices Arpino has open, by the names of their files, and what is
/// held down on those that are no keyboard.
///
/// The kernel uses a name again: a mouse that goes and a keyboard that comes
/// can both be "event7" before anyone has looked. So a name that is known says
/// nothing. The open device itself is asked whether it is still there, and one
/// that is not is closed before whatever has its name now is opened. If that is
/// a keyboard, it ends a session like any other new one.
///
/// Input thread only.
public final class LinuxDeviceTable {
    public enum Opened {
        /// Nothing for Arpino.
        case nothing
        /// It is or may be a keyboard or a mouse, and Arpino cannot read it.
        case unreadable
        case keyboard(LinuxDeviceID, held: Set<UInt16>, isExcluded: Bool)
        /// A mouse, or anything else with keys.
        case other(LinuxDeviceID)
    }

    public struct Port {
        /// Names that came, went or changed since the last call, and those of
        /// them that came. Nil when some were lost.
        public var changed: () -> (names: [String], new: Set<String>)?
        /// Nil when they cannot be listed.
        public var all: () -> [String]?
        public var exists: (String) -> Bool
        /// False once the device that was opened is gone, whatever has its name.
        public var isThere: (LinuxDeviceID) -> Bool
        public var open: (String) -> Opened
        /// Closes one that is no keyboard. Keyboards end with their run.
        public var close: (LinuxDeviceID) -> Void
        /// The keys and buttons that are down on one that is no keyboard. Nil
        /// when the kernel does not say.
        public var held: (LinuxDeviceID) -> Set<UInt16>?
        /// Tries again to settle keyboards of earlier runs, and names those of
        /// which a key may still be stuck.
        public var unsettled: () -> [String]

        public init(
            changed: @escaping () -> (names: [String], new: Set<String>)?, all: @escaping () -> [String]?,
            exists: @escaping (String) -> Bool, isThere: @escaping (LinuxDeviceID) -> Bool,
            open: @escaping (String) -> Opened, close: @escaping (LinuxDeviceID) -> Void,
            held: @escaping (LinuxDeviceID) -> Set<UInt16>?, unsettled: @escaping () -> [String]
        ) {
            (self.changed, self.all, self.exists, self.isThere) = (changed, all, exists, isThere)
            (self.open, self.close, self.held, self.unsettled) = (open, close, held, unsettled)
        }
    }

    private let port: Port
    private var known: [(name: String, id: LinuxDeviceID, isKeyboard: Bool)] = []
    /// Could not be read or asked. Closed at the next look, and opened again.
    private var doubtful: Set<LinuxDeviceID> = []
    private var unreadable: Set<String> = []
    private var unsettled: Set<String> = []
    /// Every name there was could be listed, and what changed since is known.
    private var hasEveryName = false
    private var retryAt: UInt64 = 0
    /// How often what cannot be read, or settled, is tried again.
    private let retryInterval: UInt64

    public init(port: Port, retryInterval: UInt64 = 1_000_000_000) {
        (self.port, self.retryInterval) = (port, retryInterval)
    }

    public var others: [LinuxDeviceID] { known.filter { !$0.isKeyboard }.map(\.id) }
    public var hasUnreadable: Bool { !unreadable.isEmpty || !hasEveryName }

    /// How long the next look may wait if nothing else happens, or nil.
    var nextLook: UInt64? {
        doubtful.isEmpty ? !hasUnreadable && unsettled.isEmpty ? nil : retryInterval : 0
    }

    /// The device could not be read.
    public func doubt(_ id: LinuxDeviceID) { doubtful.insert(id) }

    /// Closes what is gone, opens what is new, and tries again what could not
    /// be read.
    func look(for rounds: LinuxInputRounds, now: UInt64) -> LinuxInputOutcome {
        var names = known.filter { doubtful.contains($0.id) }.map(\.name)
        let changed = port.changed()
        if changed == nil { rounds.startAfresh() }  // something may have come and gone
        if hasEveryName, let changed { names += changed.names } else {
            let all = port.all()
            names += known.map(\.name) + (all ?? [])
            hasEveryName = all != nil
        }
        if now >= retryAt {
            names += unreadable.sorted()
            unsettled = Set(port.unsettled())
            retryAt = now + retryInterval
        }
        for name in names {
            let exists = port.exists(name)
            if let index = known.firstIndex(where: { $0.name == name }) {
                let old = known[index]
                if exists, !doubtful.contains(old.id), port.isThere(old.id) { continue }
                known.remove(at: index)
                doubtful.remove(old.id)
                if old.isKeyboard { return rounds.engine.lost(old.id, held: nil) }
                port.close(old.id)
                rounds.startAfresh()
            }
            unreadable.remove(name)
            switch exists ? port.open(name) : .unreadable {
            case .nothing: break
            case .unreadable:
                // It may have gone while it was being asked. Then there is nothing
                // to read, and whatever gets its name is new and named by `changed`.
                // One that came and went unseen may have been used meanwhile.
                if exists, port.exists(name) { unreadable.insert(name) } else if changed?.new.contains(name) == true { rounds.startAfresh() }
            case .other(let id):
                known.append((name, id, false))
                rounds.startAfresh()    // it may have been used before
            case .keyboard(let id, let held, let isExcluded):
                known.append((name, id, true))
                let outcome = rounds.engine.attach(id, held: held, isExcluded: isExcluded)
                if outcome != .running { return outcome }
            }
        }
        return rounds.engine.setUnreadable(unreadable.union(unsettled).union(hasEveryName ? [] : ["the list of devices"]))
    }

    // MARK: What is held on a device that is no keyboard

    /// For the press that may begin a tap: not 0 unless it is certain that
    /// nothing at all is held down there, be it a button or a key.
    public func heldAtPress() -> UInt64 {
        var isQuiet = true
        for id in others where ask(id)?.isEmpty != true { isQuiet = false }
        return isQuiet ? 0 : 1
    }

    /// The mouse buttons that are down now, for a new gesture baseline.
    public func heldButtons() -> UInt64 {
        others.reduce(0) { mask, id in
            (ask(id) ?? []).compactMap(LinuxKeyTable.mouseButtonIndex).reduce(mask) { $0 | 1 << UInt64($1) }
        }
    }

    private func ask(_ id: LinuxDeviceID) -> Set<UInt16>? {
        guard let held = port.held(id) else { doubt(id); return nil }
        return held.filter { !LinuxKeyTable.isProximity($0) }
    }
}
