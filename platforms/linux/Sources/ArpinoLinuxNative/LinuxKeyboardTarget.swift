import ArpinoLinuxLogic
import ArpinoWindowsLogic
import MerisiCore

/// Both the native regression fixture and the public runtime exercise the
/// identical grab, hotplug, rescue, and shutdown code.
enum LinuxKeyboardTarget: Sendable {
    case legacy(AppRuntime)
    case current(LinuxCoreInput)

    var legacy: AppRuntime? { if case .legacy(let runtime) = self { runtime } else { nil } }
    var isOpen: Bool {
        switch self {
        case .legacy(let runtime): runtime.snapshot.phase == .previewing
        case .current(let input): input.isOpen
        }
    }

    typealias StartCheck = @Sendable () -> Bool
    func issueInputStartToken() -> StartCheck? {
        switch self {
        case .legacy(let runtime):
            guard let token = runtime.issueInputStartToken() else { return nil }
            return { runtime.permitsInputStart(token) }
        case .current(let input):
            guard let token = input.runtime.issueInputStartToken() else { return nil }
            return { input.runtime.permitsInputStart(token) }
        }
    }

    func close(scrolling: Bool = false) {
        switch self {
        case .legacy(let runtime):
            runtime.relinquishUncommittedTargeting(interruptibleOnly: scrolling)
        case .current(let input):
            if scrolling { input.runtime.pageScrolled() } else { input.runtime.mouseButtonPressed() }
        }
    }

    func session(
        nowNanoseconds: @escaping () -> UInt64, pointerLocation: @escaping @Sendable () -> DesktopPoint?,
        recheckPointer: @escaping @Sendable () -> DesktopPoint?, sampleHeldButtons: @escaping () -> UInt64,
        onSlowDecision: @escaping (UInt64) -> Void
    ) -> any LinuxDeviceSession {
        switch self {
        case .legacy(let runtime):
            return WindowsHookSession(
                runtime: runtime, nowNanoseconds: nowNanoseconds, pointerLocation: pointerLocation,
                recheckPointer: recheckPointer, sampleHeldButtons: sampleHeldButtons, onSlowDecision: onSlowDecision)
        case .current(let input):
            return input.session(now: nowNanoseconds, takeAndLocate: pointerLocation,
                                 heldButtons: sampleHeldButtons, onSlowDecision: onSlowDecision)
        }
    }
}
