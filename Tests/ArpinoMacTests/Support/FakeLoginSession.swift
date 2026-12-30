import AppKit
@testable import ArpinoCore
@testable import ArpinoMac

/// Takes the place of macOS for the login session: what it announces, and whether the person can use the session.
final class FakeLoginSession: Sendable {
    enum Interruption: CaseIterable, Sendable {
        case sleep, darkScreen, otherUser, lock

        var beginning: Notification.Name {
            switch self {
            case .sleep: NSWorkspace.willSleepNotification
            case .darkScreen: NSWorkspace.screensDidSleepNotification
            case .otherUser: NSWorkspace.sessionDidResignActiveNotification
            case .lock: Notification.Name("com.apple.screenIsLocked")
            }
        }

        var end: Notification.Name {
            switch self {
            case .sleep: NSWorkspace.didWakeNotification
            case .darkScreen: NSWorkspace.screensDidWakeNotification
            case .otherUser: NSWorkspace.sessionDidBecomeActiveNotification
            case .lock: Notification.Name("com.apple.screenIsUnlocked")
            }
        }
    }

    let isUsable = Locked(true)
    /// macOS announces a lock in another place than the rest.
    private let workspace = NotificationCenter(), allProcesses = NotificationCenter()

    /// A monitor that looks by itself only as often as `pace` says. No session is open, so that is every two seconds.
    func monitor(
        of runtime: AppRuntime, pace: MacSafetyPace = .idle, stopInput: @escaping @Sendable () -> Void = {},
        sessionIsBack: @escaping @Sendable () -> Void = {}
    ) -> MacRuntimeLifecycleSafetyMonitor {
        MacRuntimeLifecycleSafetyMonitor(
            runtime: runtime, stopInput: stopInput, sessionIsBack: sessionIsBack,
            sessionIsUsable: { [isUsable] in isUsable.value }, workspace: workspace, allProcesses: allProcesses,
            pace: pace)
    }

    /// The session goes away.
    func begin(_ interruption: Interruption) {
        isUsable.value = false
        announce(interruption.beginning, of: interruption)
    }

    /// The person can use the session again.
    func end(_ interruption: Interruption) {
        isUsable.value = true
        announce(interruption.end, of: interruption)
    }

    func announce(_ name: Notification.Name, of interruption: Interruption) {
        (interruption == .lock ? allProcesses : workspace).post(name: name, object: nil)
    }
}

extension MacSafetyPace {
    /// The pace while no session is open.
    static var idle: MacSafetyPace {
        let pace = MacSafetyPace()
        pace.set(false)
        return pace
    }
}
