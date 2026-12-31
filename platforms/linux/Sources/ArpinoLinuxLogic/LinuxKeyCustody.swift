import Foundation

public struct LinuxKeyEmission: Equatable, Sendable {
    public var code: UInt16
    public var isDown: Bool
    public init(_ code: UInt16, isDown: Bool) {
        self.code = code
        self.isDown = isDown
    }
}

public enum LinuxGrabResult: Equatable, Sendable {
    case grabbed
    /// Another program holds this keyboard, so Arpino gets no keys from it.
    case busy
    /// The keyboard was unplugged.
    case gone
    case failed(code: Int32)
}

/// The system calls custody makes. All of them are meant to return at once;
/// if one does not, the guard thread takes everything away without them.
public struct LinuxKeyboardPort {
    public var grab: (LinuxDeviceID) -> LinuxGrabResult
    /// False when the keyboard may still be held.
    public var ungrab: (LinuxDeviceID) -> Bool
    /// Closes the keyboard, so that the kernel gives it back.
    public var drop: (LinuxDeviceID) -> Void
    /// No key on it is down, neither for the desktop nor physically.
    public var isAtRest: (LinuxDeviceID) -> Bool
    /// Reads it. True when every event of it so far has been handled.
    public var isHandled: (LinuxDeviceID) -> Bool
    /// Right after a grab, the desktop has seen no new key and any new
    /// physical press belongs to the queue of the grabbed keyboard.
    public var isUntouched: (LinuxDeviceID) -> Bool
    /// After a keyboard went back: lets the desktop see the release of every
    /// key whose press it saw and whose release only Arpino could see. False
    /// when a key may still be stuck there.
    public var settle: (LinuxDeviceID) -> Bool
    /// Sends one key edge from Arpino's own keyboard.
    public var emit: (LinuxKeyEmission) -> LinuxSubmission
    /// Removes Arpino's own keyboard, so that the kernel lets its keys go.
    public var removeOutput: () -> Void

    public init(
        grab: @escaping (LinuxDeviceID) -> LinuxGrabResult,
        ungrab: @escaping (LinuxDeviceID) -> Bool, drop: @escaping (LinuxDeviceID) -> Void,
        isAtRest: @escaping (LinuxDeviceID) -> Bool, isHandled: @escaping (LinuxDeviceID) -> Bool,
        isUntouched: @escaping (LinuxDeviceID) -> Bool,
        settle: @escaping (LinuxDeviceID) -> Bool,
        emit: @escaping (LinuxKeyEmission) -> LinuxSubmission, removeOutput: @escaping () -> Void
    ) {
        self.grab = grab
        self.ungrab = ungrab
        self.drop = drop
        self.isAtRest = isAtRest
        self.isHandled = isHandled
        self.isUntouched = isUntouched
        self.settle = settle
        self.emit = emit
        self.removeOutput = removeOutput
    }
}

/// Who owns each key that is down, and which keyboards Arpino holds.
///
/// The rules, all here so they can be tested without a keyboard:
///
/// - Keyboards are taken all together or not at all, in one go, and only while
///   no key is down on any of them and every event of theirs has been handled.
///   If that is not so at this moment, nothing is taken and nothing waits: the
///   tap is dropped. One keyboard that cannot be read is enough for that.
/// - A keyboard goes back while it is just as quiet. So no key is ever down
///   across a change of hands, and a press and its release always have the
///   same owner: Arpino if it held the keyboard, else the desktop.
/// - What happens to a press decides what happens to its release: seen by the
///   desktop directly, swallowed, or sent again from Arpino's own keyboard.
/// - Whenever a keyboard goes back, for whatever reason, the desktop is left
///   with no key down that is up (`letGo`, the only way back). A key pressed in
///   the instant of giving back may be lost, once; nothing is made up for it.
///
/// Used on the input thread, except for `markReleased`.
public final class LinuxKeyCustody {
    public enum Owner: Equatable, Sendable {
        /// The desktop saw the press itself.
        case desktop
        /// Core used the press; nobody else saw it.
        case consumed
        /// The press was sent again from Arpino's own keyboard.
        case resent
    }

    public enum Taking: Equatable, Sendable {
        case taken
        /// A key is, or just was, in use somewhere. Not to be tried again.
        case notNow
        case impossible(code: Int32)
    }

    private struct Keyboard {
        var down: [UInt16: Owner] = [:]
        /// Only Arpino gets its events.
        var isTaken = false
        /// Never taken: it turned out to be a mouse as well.
        var isExcluded = false
    }

    private let port: LinuxKeyboardPort
    private var keyboards: [LinuxDeviceID: Keyboard] = [:]
    /// Keyboards and mice that are there and that Arpino cannot read.
    public var unreadable: Set<String> = []
    /// What Arpino's own keyboard holds down, and for which keyboards. This
    /// belongs to that keyboard: nothing that happens to another one's record
    /// can make Arpino forget it.
    private var resent: [UInt16: Set<LinuxDeviceID>] = [:]
    private let releaseLock = NSLock()
    private var isReleased = false

    public init(port: LinuxKeyboardPort) { self.port = port }

    // MARK: Facts

    public var devices: [LinuxDeviceID] { keyboards.keys.sorted() }
    public var hasGrab: Bool { keyboards.values.contains(where: \.isTaken) }
    /// The one condition for a session: every keyboard there is, is Arpino's.
    public var ownsEveryKeyboard: Bool {
        !wasForceReleased && unreadable.isEmpty && hasGrab
            && keyboards.values.allSatisfy { $0.isTaken || $0.isExcluded }
    }
    /// Set by `forceRelease` and `markReleased`; a new run needs a new custody.
    public var wasForceReleased: Bool { releaseLock.withLock { isReleased } }

    public func isGrabbed(_ id: LinuxDeviceID) -> Bool { keyboards[id]?.isTaken == true }
    public func isExcluded(_ id: LinuxDeviceID) -> Bool { keyboards[id]?.isExcluded == true }

    public func owner(of code: UInt16, on id: LinuxDeviceID) -> Owner? { keyboards[id]?.down[code] }

    /// `held` is what was down when the keyboard was opened.
    public func attach(_ id: LinuxDeviceID, held: Set<UInt16>, isExcluded: Bool = false) {
        keyboards[id] = Keyboard(
            down: Dictionary(uniqueKeysWithValues: held.map { ($0, .desktop) }), isExcluded: isExcluded)
    }

    // MARK: Key edges

    /// Records a press after Core decided. False when Arpino had to send the
    /// key itself and that failed.
    @discardableResult
    public func pressed(_ code: UInt16, on id: LinuxDeviceID, consumed: Bool) -> Bool {
        guard !wasForceReleased, keyboards[id] != nil, keyboards[id]!.down[code] == nil else { return true }
        guard isGrabbed(id) else { keyboards[id]!.down[code] = .desktop; return true }
        keyboards[id]!.down[code] = consumed ? .consumed : .resent
        guard !consumed else { return true }
        // Recorded first, so that it is let go even if the send failed halfway.
        let isFirst = resent[code] == nil
        resent[code, default: []].insert(id)
        guard isFirst else { return true }
        switch port.emit(LinuxKeyEmission(code, isDown: true)) {
        case .sent: return true
        case .refused: resent[code] = nil; return true  // nothing went out
        case .failed: return false
        }
    }

    /// Records a release, and lets the desktop have it. False when that failed.
    @discardableResult
    public func released(_ code: UInt16, on id: LinuxDeviceID) -> Bool {
        guard !wasForceReleased, keyboards[id]?.down.removeValue(forKey: code) == .resent,
              resent[code]?.remove(id) != nil, resent[code]?.isEmpty == true
        else { return true }
        guard port.emit(LinuxKeyEmission(code, isDown: false)) == .sent else { return false }
        resent[code] = nil
        return true
    }

    /// Shows the desktop that a held modifier was used, when a key pressed
    /// with it was swallowed. Otherwise releasing Meta alone would open the
    /// application launcher. False when it could not be sent.
    public func markModifierUsed() -> Bool {
        guard !resent.isEmpty, !wasForceReleased else { return true }
        let key = LinuxKeyTable.harmless
        resent[key] = []
        switch port.emit(LinuxKeyEmission(key, isDown: true)) {
        case .refused: resent[key] = nil; return true
        case .failed: return false
        case .sent: break
        }
        guard port.emit(LinuxKeyEmission(key, isDown: false)) == .sent else { return false }
        resent[key] = nil
        return true
    }

    // MARK: Taking and giving back

    public static let couldNotGiveBack: Int32 = -1
    /// Another program holds a keyboard, or there is none.
    public static let notOwned: Int32 = -2
    /// The desktop may still see a key down that is up.
    public static let keyMayBeStuck: Int32 = -3
    public static let notReadable: Int32 = -4

    /// Takes every keyboard, or none of them.
    public func take() -> Taking {
        guard !wasForceReleased else { return .notNow }
        guard unreadable.isEmpty else { return .impossible(code: Self.notReadable) }
        let wanted = devices.filter { !isExcluded($0) }
        guard !wanted.isEmpty else { return .impossible(code: Self.notOwned) }
        // One that is still held for a key of the last session counts too, and
        // so does what is held on a keyboard that is never taken.
        guard wanted.allSatisfy(isQuiet),
              devices.filter(isExcluded).allSatisfy({ port.isAtRest($0) && port.isHandled($0) })
        else { return .notNow }
        let missing = wanted.filter { !isGrabbed($0) }
        for id in missing {
            let result = port.grab(id)
            if result == .grabbed { keyboards[id]!.isTaken = true; continue }
            if let failure = letGo(missing.filter(isGrabbed)) { return .impossible(code: failure) }
            switch result {
            case .failed(let code): return .impossible(code: code)
            case .gone: return .notNow  // reading it will say so
            case .busy, .grabbed: return .impossible(code: Self.notOwned)
            }
        }
        guard !missing.allSatisfy(port.isUntouched) else { return .taken }
        return letGo(missing).map { .impossible(code: $0) } ?? .notNow
    }

    /// Gives back each keyboard whose keys are up. The others follow at a
    /// later call. Returns why one could not be given back.
    public func giveBack() -> Int32? {
        wasForceReleased ? nil : letGo(devices.filter { isGrabbed($0) && isQuiet($0) })
    }

    /// Read last: a key pressed and released before that shows here, and one
    /// after it in `isUntouched`.
    private func isQuiet(_ id: LinuxDeviceID) -> Bool {
        keyboards[id]!.down.isEmpty && port.isAtRest(id) && port.isHandled(id)
    }

    /// The only way back, whatever came before. The desktop gets a keyboard's
    /// events from the start of the call on, so whatever is read after it
    /// belongs to the desktop. Nil when all went well.
    private func letGo(_ ids: [LinuxDeviceID], closing: Bool = false) -> Int32? {
        var failure: Int32?
        for id in ids {
            if !port.ungrab(id) {
                failure = Self.couldNotGiveBack
                // Its keyboard stays marked, and `forceRelease` follows.
                guard closing else { continue }
                port.drop(id)
            }
            keyboards[id]!.isTaken = false
            if !port.settle(id) { failure = failure ?? Self.keyMayBeStuck }
        }
        return failure
    }

    // MARK: Ending

    /// Lets go of every key and every keyboard, for good. Input thread.
    public func forceRelease() {
        markReleased()
        for code in resent.keys.sorted() where port.emit(LinuxKeyEmission(code, isDown: false)) != .sent {
            port.removeOutput()
            break
        }
        resent = [:]
        _ = letGo(devices.filter(isGrabbed), closing: true)
        for id in devices { keyboards[id]!.down = [:] }
    }

    /// Nothing is taken or sent any more. Any thread, at once: the devices
    /// themselves are taken away by `LinuxRescue`.
    public func markReleased() { releaseLock.withLock { isReleased = true } }
}
