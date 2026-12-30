import AppKit
import ArpinoCore
import CoreGraphics
import Foundation

/// Stops Arpino when the Mac sleeps, its screen sleeps or locks, another user takes over, or the login session is not
/// usable for another reason. macOS announces most of these. The monitor also looks itself: every 100 ms while a
/// session is open, and every 2 s while none is (`MacSafetyPace`).
///
/// The interruption lasts until `recover`. The return of the session is only reported.
public final class MacRuntimeLifecycleSafetyMonitor: @unchecked Sendable {
    static let interval = 100_000_000
    static let idleInterval = 2_000_000_000

    private enum State {
        case safe
        /// macOS has announced that the session goes away. Until the Mac sleeps, it can still look usable.
        case goingAway
        /// The session was found unusable.
        case away
        /// The session is usable again, and nothing has ended the interruption yet.
        case back
        /// For good.
        case stopped
    }

    private let interruptArpino: @Sendable () -> Void
    private let sessionIsBack: @Sendable () -> Void
    private let sessionIsUsable: @Sendable () -> Bool
    private let workspace: NotificationCenter
    /// macOS announces a lock only here.
    private let allProcesses: NotificationCenter
    private let pace: MacSafetyPace

    /// Held while Arpino is interrupted or recovers. So neither can begin in the middle of the other, and `stop()`
    /// waits for both.
    private let lock = NSLock()
    private var state = State.safe
    private var announcements: [MacCancellation] = []
    private var timer: MacPacedTimer?

    /// - Parameters:
    ///   - stopInput: Runs after the runtime has let go of everything.
    ///   - sessionIsBack: The session is usable again. That alone starts nothing.
    public convenience init(
        runtime: AppRuntime, stopInput: @escaping @Sendable () -> Void, sessionIsBack: @escaping @Sendable () -> Void
    ) {
        self.init(
            runtime: runtime, stopInput: stopInput, sessionIsBack: sessionIsBack,
            sessionIsUsable: { MacRuntimeSessionReadiness.current() },
            workspace: NSWorkspace.shared.notificationCenter,
            allProcesses: DistributedNotificationCenter.default(), pace: .shared)
    }

    init(
        runtime: AppRuntime, stopInput: @escaping @Sendable () -> Void, sessionIsBack: @escaping @Sendable () -> Void,
        sessionIsUsable: @escaping @Sendable () -> Bool, workspace: NotificationCenter,
        allProcesses: NotificationCenter, pace: MacSafetyPace
    ) {
        interruptArpino = {
            runtime.handleSafetyFailure(.systemSessionUnavailable)
            stopInput()
        }
        self.sessionIsBack = sessionIsBack
        self.sessionIsUsable = sessionIsUsable
        self.workspace = workspace
        self.allProcesses = allProcesses
        self.pace = pace
    }

    /// Call this once.
    public func start() {
        let begins: @Sendable () -> Void = { [weak self] in self?.sessionGoesAway() }
        let ends: @Sendable () -> Void = { [weak self] in self?.look(anInterruptionEnded: true) }
        let announcements = [
            workspace.observe(NSWorkspace.willSleepNotification) { _ in begins() },
            workspace.observe(NSWorkspace.screensDidSleepNotification) { _ in begins() },
            workspace.observe(NSWorkspace.sessionDidResignActiveNotification) { _ in begins() },
            allProcesses.observe(MacLoginWindowCompatibility.screenLockedNotification) { _ in begins() },
            workspace.observe(NSWorkspace.didWakeNotification) { _ in ends() },
            workspace.observe(NSWorkspace.screensDidWakeNotification) { _ in ends() },
            workspace.observe(NSWorkspace.sessionDidBecomeActiveNotification) { _ in ends() },
            allProcesses.observe(MacLoginWindowCompatibility.screenUnlockedNotification) { _ in ends() },
        ]
        let timer = MacPacedTimer(
            queue: DispatchQueue(label: "works.merisi.arpino.login-session", qos: .userInteractive),
            pace: pace, interval: Self.interval, idleInterval: Self.idleInterval) { [weak self] in self?.look() }
        lock.withLock { (self.announcements, self.timer) = (announcements, timer) }
        timer.start()
    }

    /// Nothing is interrupted and nothing recovers after this.
    public func stop() {
        let (announcements, timer) = lock.withLock {
            state = .stopped
            defer { (self.announcements, self.timer) = ([], nil) }
            return (self.announcements, self.timer)
        }
        timer?.cancel()
        announcements.forEach { $0.cancel() }
    }

    // MARK: Interruptions

    private func sessionGoesAway() {
        lock.withLock { if state != .stopped { interruptLocked(.goingAway) } }
    }

    /// The timer looks, and so does each announcement that an interruption has ended. An unusable session interrupts
    /// Arpino, also when macOS has announced nothing. Without an announcement, the session is back only if it was found
    /// unusable before.
    func look(anInterruptionEnded: Bool = false) {
        let isBack = lock.withLock {
            guard sessionIsUsableLocked(), state == .away || (state == .goingAway && anInterruptionEnded)
            else { return false }
            state = .back
            return true
        }
        if isBack { sessionIsBack() }
    }

    private func sessionIsUsableLocked() -> Bool {
        guard state != .stopped else { return false }
        if sessionIsUsable() { return true }
        interruptLocked(.away)
        return false
    }

    private func interruptLocked(_ next: State) {
        if state == .safe { interruptArpino() }
        state = next
    }

    // MARK: Work that needs the session

    /// Ends the interruption and runs `work`, if the login session is usable.
    ///
    /// A person who chooses Resume uses the session, so it is there. Without the person, it must have come back.
    @discardableResult
    public func recover(byPerson: Bool, _ work: () -> Void) -> Bool {
        lock.withLock {
            guard sessionIsUsableLocked(), byPerson || state == .safe || state == .back else { return false }
            state = .safe
            work()
            return true
        }
    }

    /// Runs `work` if there is no interruption and the login session is usable.
    @discardableResult
    public func performIfSessionSafe(_ work: () -> Void) -> Bool {
        lock.withLock {
            guard sessionIsUsableLocked(), state == .safe else { return false }
            work()
            return true
        }
    }
}

/// Names that Apple does not document. If a future macOS drops them, Arpino no longer notices a lock while the display
/// is on. Sleep, a change of user and the session itself have documented signals.
enum MacLoginWindowCompatibility {
    static let screenLockedNotification = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlockedNotification = Notification.Name("com.apple.screenIsUnlocked")
    static let screenLockedSessionKey = "CGSSessionScreenIsLocked"
}

/// Whether the person can use this login session now: they are logged in, and the screen is awake, not locked and shows
/// this session.
public enum MacRuntimeSessionReadiness {
    public static func current() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() else { return false }
        return evaluate(session: session as NSDictionary,
                        mainDisplayIsAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0)
    }

    static func evaluate(session: NSDictionary, mainDisplayIsAsleep: Bool) -> Bool {
        guard !mainDisplayIsAsleep,
              strictBoolean(in: session, key: kCGSessionOnConsoleKey as String) == true,
              strictBoolean(in: session, key: kCGSessionLoginDoneKey as String) == true
        else { return false }

        // macOS usually leaves this key out while the screen is not locked. Anything but a real `false` counts as
        // locked.
        let lockedKey = MacLoginWindowCompatibility.screenLockedSessionKey
        return session.object(forKey: lockedKey) == nil || strictBoolean(in: session, key: lockedKey) == false
    }

    private static func strictBoolean(in session: NSDictionary, key: String) -> Bool? {
        guard let rawValue = session.object(forKey: key) else { return nil }
        let object = rawValue as AnyObject
        guard CFGetTypeID(object) == CFBooleanGetTypeID() else { return nil }
        return rawValue as? Bool
    }
}
