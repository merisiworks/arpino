import Foundation
import MerisiCore

// Decides when Arpino must let go of the keyboard and the pointer. The native
// layer (SystemEvents.swift) only translates Windows messages into
// `WindowsSystemEvent`; every decision is here, where it is tested.
//
// Mirrors MacRuntimeLifecycleSafetyMonitor.swift. On the Mac, sleep, display
// sleep, lock and session resignation all take one path
// (`onInterruption`, lines 87-91 and 253-257 of that file): close pointer
// output, then `runtime.handleSafetyFailure(.systemSessionUnavailable)`, then
// stop the input tap, in that order, all before anything can restart. Wake,
// unlock and session-active are separate "resumption" signals that carry no
// authority by themselves (lines 18-24, 357-367): listening comes back only
// through recovery that passes the session gate. Here the gate is "no other
// blocking condition remains", and the return actions are the Mac's explicit
// recovery sequence (MerisiAppDelegate `performExplicitRecoveryAttempt`:
// restart the tap, replace the environment).

public enum WindowsSystemEvent: Equatable, Sendable {
    /// WTS_SESSION_LOCK
    case sessionLocked
    /// WTS_SESSION_UNLOCK
    case sessionUnlocked
    /// WTS_CONSOLE_DISCONNECT or WTS_REMOTE_DISCONNECT: another user or
    /// a remote client took the session.
    case consoleDisconnected
    /// WTS_CONSOLE_CONNECT or WTS_REMOTE_CONNECT
    case consoleConnected
    /// PBT_APMSUSPEND
    case suspending
    /// PBT_APMRESUMEAUTOMATIC or PBT_APMRESUMESUSPEND
    case resumed
    /// WM_QUERYENDSESSION
    case endSessionQuery
    /// WM_ENDSESSION with a true wParam
    case endSession
    /// The input desktop is, or is no longer, one this process may not use
    /// (the "Winlogon" desktop, or one that cannot be opened).
    case inputDesktopChanged(isSecure: Bool)
    /// The foreground window changed. Integrity levels are the token's
    /// integrity RID (medium 0x2000, high 0x3000, system 0x4000). Pass 0 for
    /// `ownIntegrity` when ours could not be read, which fails safe. `nil`
    /// for the foreground means the window's process could not be read.
    case foregroundChanged(ownIntegrity: UInt32, foregroundIntegrity: UInt32?)
    /// There is no foreground window at all (the desktop between two
    /// windows). Nothing is there to act on, which is not the same as a
    /// window that could not be read.
    case foregroundWindowGone
}

public enum WindowsLifecycleAction: Equatable, Sendable {
    /// Close pointer output and end the session. The runtime then fails open:
    /// the Mac's `closeOutput()` followed by `handleSafetyFailure`.
    case closeOutputAndEndSession
    case stopHook
    case startHook
    /// Read the real modifier state again: keys may have changed while the
    /// hook was not watching.
    case resynchronizeModifiers
    /// Build a fresh environment and hand it to the runtime, only if the
    /// authority permits pointer posting (the Mac's
    /// `replaceEnvironmentIfOperationallyReady`).
    case replaceEnvironment
    case refreshTray
    case prepareForTermination
}

public struct WindowsLifecyclePolicy: Equatable, Sendable {
    private var sessionIsLocked = false
    private var consoleIsDisconnected = false
    private var isSuspended = false
    private var onSecureDesktop = false
    /// An administrator window is in front, or its integrity cannot be read.
    private var foregroundIsProtected = false
    private var isTerminating = false
    /// Output has been closed for a blocking condition that still stands.
    private var outputIsClosed = false
    private var hookIsStopped = false

    public init() {}

    /// Locked, disconnected and suspended all report as `.sessionLocked`: the
    /// tray wording for them is the same.
    public var protectedContext: WindowsProtectedContext? {
        if sessionIsLocked || consoleIsDisconnected || isSuspended { return .sessionLocked }
        if onSecureDesktop { return .secureDesktop }
        if foregroundIsProtected { return .elevatedForegroundWindow }
        return nil
    }

    /// While the session cannot be used, all three are false.
    ///
    /// With an administrator window in front, listening and filtering stay
    /// permitted and posting does not. Windows (UIPI) drops synthetic input
    /// aimed at a higher-integrity window, so a click would silently go
    /// nowhere. Core's kernel requires `permitsPointerPosting` (all three) to
    /// start a session and to keep one, and `operationalAuthorityDidRefresh`
    /// fails open the moment it is false; the runtime's own check maps it to
    /// `.pointerPostingPermissionLost`. So the activation key opens nothing
    /// over an administrator window and the hook keeps running: switching to
    /// another window makes the authority ready again at once, without a
    /// hook restart. Listening and filtering stay true because the hook
    /// itself is healthy; reporting them false would claim a lost hook.
    public var operationalAuthority: OperationalAuthority {
        if isTerminating || hookMustBeStopped {
            return OperationalAuthority(
                listenPermission: false, filterPermission: false, postPermission: false
            )
        }
        if foregroundIsProtected {
            return OperationalAuthority(
                listenPermission: true, filterPermission: true, postPermission: false
            )
        }
        return .ready
    }

    private var hookMustBeStopped: Bool {
        sessionIsLocked || consoleIsDisconnected || isSuspended || onSecureDesktop
    }

    /// Updates the state and returns what the native layer must do, in order.
    /// A repeated event returns nothing.
    public mutating func handle(_ event: WindowsSystemEvent) -> [WindowsLifecycleAction] {
        // After shutdown began nothing may bring listening back.
        guard !isTerminating else { return [] }

        let contextBefore = protectedContext
        let wasBlocked = outputIsClosed
        let foregroundWasProtected = foregroundIsProtected

        switch event {
        case .sessionLocked: sessionIsLocked = true
        case .sessionUnlocked: sessionIsLocked = false
        case .consoleDisconnected: consoleIsDisconnected = true
        case .consoleConnected: consoleIsDisconnected = false
        case .suspending: isSuspended = true
        case .resumed: isSuspended = false
        case .inputDesktopChanged(let isSecure): onSecureDesktop = isSecure
        case .foregroundChanged(let own, let foreground):
            // An unreadable process is treated as protected. Equal or lower
            // integrity is a window Windows lets us drive.
            if let foreground {
                foregroundIsProtected = foreground > own
            } else {
                foregroundIsProtected = true
            }
        case .foregroundWindowGone:
            foregroundIsProtected = false
        case .endSessionQuery, .endSession:
            // The query may be vetoed by another program, but Core's quitting
            // phase cannot be undone, so shutdown is treated as certain: the
            // safe direction is to let go of the keyboard. Same order as the
            // monitor: output first, then the hook, then the runtime.
            isTerminating = true
            var actions: [WindowsLifecycleAction] = []
            if !outputIsClosed { actions.append(.closeOutputAndEndSession) }
            if !hookIsStopped { actions.append(.stopHook) }
            actions.append(.prepareForTermination)
            outputIsClosed = true
            hookIsStopped = true
            return actions
        }

        let hookBlocked = hookMustBeStopped
        let blocked = hookBlocked || foregroundIsProtected
        var actions: [WindowsLifecycleAction] = []

        // Going away: output first, then the hook (Mac lines 87-91).
        if blocked && !outputIsClosed {
            actions.append(.closeOutputAndEndSession)
            outputIsClosed = true
        }
        if hookBlocked && !hookIsStopped {
            actions.append(.stopHook)
            hookIsStopped = true
        }
        // Coming back: hook, modifiers, environment, tray.
        if !hookBlocked && hookIsStopped {
            actions.append(.startHook)
            actions.append(.resynchronizeModifiers)
            hookIsStopped = false
        }
        // An administrator window gave the focus back: a hook running at a
        // lower integrity level may not have seen keys pressed or released
        // while that window had the focus, so the held state is read again.
        if foregroundWasProtected, !foregroundIsProtected, !hookBlocked,
           !actions.contains(.resynchronizeModifiers) {
            actions.append(.resynchronizeModifiers)
        }
        if !blocked { outputIsClosed = false }
        if wasBlocked && operationalAuthority.permitsPointerPosting {
            actions.append(.replaceEnvironment)
        }
        if protectedContext != contextBefore { actions.append(.refreshTray) }
        return actions
    }
}
