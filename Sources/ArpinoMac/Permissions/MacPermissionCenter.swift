import Foundation

/// What an explicit permission check did.
public enum MacPermissionRequestOutcome: Equatable, Sendable {
    case alreadyGranted
    /// macOS was asked, and nothing suggests it cannot show its prompt.
    case askedMacOS
    /// macOS was asked, but it probably shows no prompt. A hint to open System Settings, never a grant of anything.
    case needsSystemSettings
}

/// Keeps the last answer about the one permission that Arpino needs, and reports each change.
///
/// Only an explicit request by the person can show a prompt. Every other check is silent.
public final class MacPermissionCenter: @unchecked Sendable {
    private struct Monitor {
        let id: UInt64
        let check: @Sendable () -> Void
        let timer: MacPacedTimer
        let announcements: MacCancellation
    }

    private let lock = NSLock()
    private let refreshLock = NSLock()
    private let monitorQueue = DispatchQueue(
        label: "works.merisi.arpino.permission-monitor",
        qos: .userInitiated
    )
    private let read: @Sendable () -> MacPermission
    private let ask: @Sendable () -> Void
    private let promptIsUsedUp: @Sendable () -> Bool
    private let recordRequest: @Sendable () -> Void
    private var lastAnswer: MacPermission
    private var lastMonitorID: UInt64 = 0
    private var monitor: Monitor?

    public convenience init() {
        self.init(
            read: { .now() },
            ask: { MacPermission.ask() },
            promptIsUsedUp: { !MacPermission.requestShowsMessage || MacPermissionPromptRecord.promptIsUsedUp() },
            recordRequest: { MacPermissionPromptRecord.recordRequest() }
        )
    }

    init(
        read: @escaping @Sendable () -> MacPermission,
        ask: @escaping @Sendable () -> Void,
        promptIsUsedUp: @escaping @Sendable () -> Bool,
        recordRequest: @escaping @Sendable () -> Void
    ) {
        self.read = read
        self.ask = ask
        self.promptIsUsedUp = promptIsUsedUp
        self.recordRequest = recordRequest
        lastAnswer = read()
    }

    deinit { stopMonitoring() }

    /// The last answer of macOS. This does not ask again, so the keyboard tap can read it while an event waits.
    public var permission: MacPermission { lock.withLock { lastAnswer } }
    public var isGranted: Bool { permission == .granted }

    /// Asks macOS again, without a prompt.
    @discardableResult
    public func refresh() -> MacPermission { refresh { _ in } }

    private func refresh(ifChanged report: (MacPermission) -> Void) -> MacPermission {
        refreshLock.withLock {
            let answer = read()
            let hasChanged = lock.withLock {
                defer { lastAnswer = answer }
                return lastAnswer != answer
            }
            if hasChanged { report(answer) }
            return answer
        }
    }

    /// Checks the permission again and again, and reports each change.
    ///
    /// The check runs every `intervalNanoseconds` while a session is open, and at once when one opens. The rest of the
    /// time it runs every `idleIntervalNanoseconds`.
    ///
    /// The idle interval is short on purpose. Every key goes through the keyboard tap, and a tap that has lost its
    /// permission must go away quickly. macOS also announces a change in `permissionChanges`. The check then runs at
    /// once.
    public func startMonitoring(
        intervalNanoseconds: Int = 100_000_000,
        idleIntervalNanoseconds: Int = 500_000_000,
        pace: MacSafetyPace,
        permissionChanges: NotificationCenter,
        permissionDidChange: @escaping @Sendable (MacPermission) -> Void
    ) {
        let id = lock.withLock {
            lastMonitorID &+= 1
            return lastMonitorID
        }
        let check: @Sendable () -> Void = { [weak self] in
            guard let self, isCurrentMonitor(id) else { return }
            // `permissionDidChange` runs under the lock of the refresh, so it must not refresh again. A refresh by the
            // person (Check Permissions…) thus comes completely before or after it. A loss that was read earlier cannot
            // stop a listener that the person has just started again.
            _ = refresh { permission in
                if self.isCurrentMonitor(id) { permissionDidChange(permission) }
            }
        }
        let timer = MacPacedTimer(queue: monitorQueue, pace: pace, interval: intervalNanoseconds,
                                  idleInterval: idleIntervalNanoseconds, check: check)
        // The new answer can come a moment after the announcement, so ask now and twice more.
        let announcements = permissionChanges.observe(Self.accessibilityPermissionChanged) { [weak self] _ in
            guard let self else { return }
            checkPermissionsSoon()
            for delay in [0.25, 1.0] {
                monitorQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.checkPermissionsSoon()
                }
            }
        }
        replaceMonitor(with: Monitor(id: id, check: check, timer: timer, announcements: announcements))
        timer.start()
    }

    /// macOS sends this to every process when the Accessibility permission of an app changes.
    static let accessibilityPermissionChanged = Notification.Name("com.apple.accessibility.api")

    public func stopMonitoring() { replaceMonitor(with: nil) }

    private func replaceMonitor(with monitor: Monitor?) {
        let former = lock.withLock {
            defer { self.monitor = monitor }
            return self.monitor
        }
        former?.announcements.cancel()
        former?.timer.cancel()
    }

    private func isCurrentMonitor(_ id: UInt64) -> Bool {
        lock.withLock { monitor?.id == id }
    }

    /// Runs the monitor's check now, on its own queue. The app calls this when the person comes back to Arpino, perhaps
    /// from System Settings, so that they do not have to wait for the next check.
    public func checkPermissionsSoon() {
        guard let check = lock.withLock({ monitor?.check }) else { return }
        monitorQueue.async(execute: check)
    }

    /// Asks macOS for the permission when it is missing.
    ///
    /// Where macOS can prompt, it does so only while the permission is undecided. When it will probably show nothing,
    /// the outcome says so, and the caller can open System Settings. macOS is always asked first, because that puts
    /// Arpino where the person can choose it there.
    public func requestAccessFromExplicitUserAction() -> MacPermissionRequestOutcome {
        guard read() != .granted else { return .alreadyGranted }
        let isUsedUp = promptIsUsedUp()
        ask()
        recordRequest()
        return isUsedUp ? .needsSystemSettings : .askedMacOS
    }

    /// For a person who has taken Arpino out of the list in System Settings and wants to add it again: a new request
    /// puts Arpino into the menu behind the + button. This does nothing if macOS could show a prompt.
    public func askAgainWithoutPrompt() {
        if promptIsUsedUp() { ask() }
    }
}

/// Guesses whether macOS 27.2 can still show its prompt, to decide when to offer System Settings as well. It is a hint
/// for help, and never feeds the permission checks themselves.
///
/// Arpino remembers that it has asked: a permission asked for before and still missing was probably refused. The guess
/// is wrong after an outside reset of privacy settings, or while a prompt is still open, and then System Settings opens
/// beside the prompt.
enum MacPermissionPromptRecord {
    private static let key = "permissionWasRequested"

    static func promptIsUsedUp(
        defaults: UserDefaults = .standard, isRefused: () -> Bool = MacPermission.isRefused
    ) -> Bool {
        defaults.bool(forKey: key) || isRefused()
    }

    static func recordRequest(defaults: UserDefaults = .standard) { defaults.set(true, forKey: key) }
}
