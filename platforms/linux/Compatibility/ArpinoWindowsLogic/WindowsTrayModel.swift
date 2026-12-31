import Foundation
import MerisiCore

/// Situations where Windows itself forbids Arpino to act. In all of them
/// Arpino stops consuming keys; it never raises its own rights to get around it.
public enum WindowsProtectedContext: Equatable, Sendable, CaseIterable {
    case elevatedForegroundWindow
    case secureDesktop
    case sessionLocked
}

/// What the tray needs to know besides Core's runtime status.
public struct WindowsHostFacts: Equatable, Sendable {
    public var hookInstalled: Bool
    public var protectedContext: WindowsProtectedContext?
    /// One short line from the configuration loader, nil when all is well.
    public var configurationProblem: String?
    public var userPaused: Bool

    public init(
        hookInstalled: Bool = true,
        protectedContext: WindowsProtectedContext? = nil,
        configurationProblem: String? = nil,
        userPaused: Bool = false
    ) {
        self.hookInstalled = hookInstalled
        self.protectedContext = protectedContext
        self.configurationProblem = configurationProblem
        self.userPaused = userPaused
    }
}

/// The sentences that name something only one system has. The default is the
/// Windows text; another host passes its own.
public struct WindowsTrayWording: Equatable, Sendable {
    public struct Context: Equatable, Sendable {
        public var tooltipPhrase: String
        public var statusLine: String
        public var problemLine: String?

        public init(tooltipPhrase: String, statusLine: String, problemLine: String? = nil) {
            self.tooltipPhrase = tooltipPhrase
            self.statusLine = statusLine
            self.problemLine = problemLine
        }
    }

    public var elevatedForegroundWindow: Context
    public var secureDesktop: Context
    public var sessionLocked: Context

    public init(elevatedForegroundWindow: Context, secureDesktop: Context, sessionLocked: Context) {
        self.elevatedForegroundWindow = elevatedForegroundWindow
        self.secureDesktop = secureDesktop
        self.sessionLocked = sessionLocked
    }

    public static let windows = WindowsTrayWording(
        elevatedForegroundWindow: Context(
            tooltipPhrase: "cannot control this window",
            statusLine: "Arpino is not controlling this window.",
            problemLine: "Arpino cannot control this window because it is running as administrator."),
        secureDesktop: Context(
            tooltipPhrase: "waiting (security prompt)",
            statusLine: "Arpino is waiting while Windows shows a security prompt."),
        sessionLocked: Context(
            tooltipPhrase: "waiting (PC locked)",
            statusLine: "Arpino is waiting while the PC is locked."))
}

public enum WindowsTrayIconState: Equatable, Sendable {
    case ready, paused, attention
}

public enum WindowsTrayItemID: Equatable, Sendable {
    case pauseOrResume, emergencyRelease, reloadConfiguration, openConfigurationFolder, quit
}

public enum WindowsTrayMenuItem: Equatable, Sendable {
    case action(id: WindowsTrayItemID, title: String, isEnabled: Bool, isChecked: Bool)
    case separator
}

public struct WindowsTrayModel: Equatable, Sendable {
    /// The Windows tray tooltip holds 127 characters plus a terminator.
    public static let tooltipLimit = 127

    public let tooltip: String
    public let statusLine: String
    public let problemLine: String?
    public let items: [WindowsTrayMenuItem]
    public let icon: WindowsTrayIconState

    public static func make(
        status: RuntimeStatus, facts: WindowsHostFacts, wording: WindowsTrayWording = .windows
    ) -> WindowsTrayModel {
        let view = view(status: status, facts: facts, wording: wording)
        let pauseTitle = view.offersPause ? "Pause Arpino" : "Resume Arpino"
        func action(_ id: WindowsTrayItemID, _ title: String, _ enabled: Bool = true) -> WindowsTrayMenuItem {
            .action(id: id, title: title, isEnabled: enabled, isChecked: false)
        }
        // Same rule as the Mac menu: nothing but Quit and Emergency release
        // works once Arpino is shutting down.
        let live = !view.isQuitting
        return WindowsTrayModel(
            tooltip: clamp("Arpino: \(view.tooltipPhrase)"),
            statusLine: view.statusLine,
            problemLine: view.problemLine,
            items: [
                action(.pauseOrResume, pauseTitle, live),
                action(.emergencyRelease, "Emergency release"),
                .separator,
                action(.reloadConfiguration, "Reload configuration", live),
                action(.openConfigurationFolder, "Open configuration folder"),
                .separator,
                action(.quit, "Quit Arpino"),
            ],
            icon: view.icon
        )
    }

    private struct View {
        var tooltipPhrase: String
        var statusLine: String
        var problemLine: String?
        var icon: WindowsTrayIconState
        var offersPause: Bool
        var isQuitting = false
    }

    private static let genericNotReady = "Arpino is not ready. Choose Resume to try again."

    private static func view(
        status: RuntimeStatus, facts: WindowsHostFacts, wording: WindowsTrayWording
    ) -> View {
        let configProblem = facts.configurationProblem
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }

        // Exhaustive on purpose: a new Core status must be worded here.
        switch status {
        case .quitting:
            return View(tooltipPhrase: "quitting", statusLine: "Arpino is quitting.",
                        problemLine: nil, icon: .paused, offersPause: false, isQuitting: true)
        case .stopped:
            return View(tooltipPhrase: "stopped",
                        statusLine: "Arpino is stopped. Your keys work as usual.",
                        problemLine: configProblem, icon: configProblem == nil ? .paused : .attention,
                        offersPause: false)
        case .paused:
            return pausedView(configProblem)
        // These cancellations end the action but leave the runtime ready.
        // A paused or blocked host still takes priority over the notice.
        case .previewReady, .previewActive, .unavailable(.quickControlChanged),
             .unavailable(.clickCancelledByKey), .unavailable(.freeModeDisplayMismatch):
            if facts.userPaused { return pausedView(configProblem) }
            // Protected contexts win over "ready": the person must not be told
            // Arpino works while Windows is refusing it.
            if let context = facts.protectedContext {
                let text: WindowsTrayWording.Context
                switch context {
                case .elevatedForegroundWindow: text = wording.elevatedForegroundWindow
                case .secureDesktop: text = wording.secureDesktop
                case .sessionLocked: text = wording.sessionLocked
                }
                // A context the person can do something about asks for attention.
                return View(tooltipPhrase: text.tooltipPhrase, statusLine: text.statusLine,
                            problemLine: text.problemLine,
                            icon: text.problemLine == nil ? .paused : .attention, offersPause: true)
            }
            if !facts.hookInstalled {
                return View(tooltipPhrase: "cannot see the keyboard",
                            statusLine: "Arpino is not listening. Your keys work as usual.",
                            problemLine: "Arpino cannot see the keyboard right now. Choose Resume to try again.",
                            icon: .attention, offersPause: false)
            }
            if case .unavailable(let reason) = status, configProblem == nil {
                return View(tooltipPhrase: "action cancelled", statusLine: "Arpino is ready.",
                            problemLine: unavailableText(reason), icon: .attention, offersPause: true)
            }
            let active = status == .previewActive
            return View(tooltipPhrase: configProblem == nil ? (active ? "grid open" : "ready") : "check configuration",
                        statusLine: active ? "The grid is open. Press Escape to close it." : "Arpino is ready.",
                        problemLine: configProblem, icon: configProblem == nil ? .ready : .attention,
                        offersPause: true)
        case .unavailable(let reason):
            if facts.userPaused { return pausedView(configProblem) }
            let text = unavailableText(reason)
            if case .activeWindow = reason {
                return View(tooltipPhrase: "window grid unavailable",
                            statusLine: "Arpino cannot use the window grid right now.",
                            problemLine: text, icon: .attention, offersPause: true)
            }
            return View(tooltipPhrase: "not listening",
                        statusLine: "Arpino is not listening. Your keys work as usual.",
                        problemLine: text, icon: .attention, offersPause: false)
        }
    }

    private static func pausedView(_ configProblem: String?) -> View {
        View(tooltipPhrase: "paused", statusLine: "Arpino is paused. Your keys work as usual.",
             problemLine: configProblem, icon: configProblem == nil ? .paused : .attention,
             offersPause: false)
    }

    private static func unavailableText(_ reason: RuntimeUnavailableReason) -> String {
        switch reason {
        case .activeWindow(let failure):
            switch failure {
            case .unavailable: "Arpino could not read this window. Try another window."
            case .changed: "The window changed, so Arpino closed the grid."
            case .spanningDisplays: "Arpino cannot use a window that spans several screens yet."
            case .unsupported: "Arpino does not support this window action."
            }
        case .quickControlChanged: "The control changed or the page scrolled. Nothing was clicked. Open Quick Mode again."
        case .clickCancelledByKey: "A key was pressed before the click. Nothing was clicked."
        case .freeModeDisplayMismatch: "Move the pointer to the screen with the grid and open Free Mode again."
        case .noDisplay: "Arpino cannot find a screen. Connect a screen, then choose Resume."
        case .tapFailure: "Arpino cannot see the keyboard right now. Choose Resume to try again."
        case .runtimeHeartbeatStalled: "Arpino stopped responding, so your keys work as usual. Choose Resume to try again."
        case .systemSessionUnavailable: "Arpino is waiting until you are back at this PC."
        case .pointerReleaseUnconfirmed: "A mouse button may still be held down. Quit Arpino before trying again."
        // macOS permission reasons: Windows has no such permissions.
        case .inputMonitoring, .activeFiltering, .pointerPosting,
             .accessibilityPermissionLost, .inputMonitoringPermissionLost, .pointerPostingPermissionLost:
            genericNotReady
        }
    }

    private static func clamp(_ text: String) -> String {
        guard text.count > tooltipLimit else { return text }
        return String(text.prefix(tooltipLimit - 1)) + "…"
    }
}
