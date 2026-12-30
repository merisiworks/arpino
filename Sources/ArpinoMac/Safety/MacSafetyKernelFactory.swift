import ArpinoCore

/// Builds the safety kernel from the parts the app uses: the macOS permission, the system clock and the one output that
/// posts pointer events.
public enum MacSafetyKernelFactory {
    public static func make(
        permissionCenter: MacPermissionCenter,
        pointerActionsSwitch: MacPointerActionsSwitch,
        frontAppChanges: FrontAppChanges
    ) -> SafetyKernel {
        make(
            permissionCenter: permissionCenter,
            monotonicNowNanoseconds: { MacContinuousClock.system.nowNanoseconds() },
            pointerActionsSwitch: pointerActionsSwitch,
            pointerOutputParts: .production,
            pressWillFollow: { [weak frontAppChanges] in frontAppChanges?.pressWillFollow(at: $0) ?? {} },
            pace: .shared
        )
    }

    static func make(
        permissionCenter: MacPermissionCenter,
        monotonicNowNanoseconds: @escaping () -> UInt64,
        pointerActionsSwitch: MacPointerActionsSwitch,
        pointerOutputParts parts: MacPointerOutputParts,
        pressWillFollow: @escaping MacPointerEffectOutput.PressNotice = { _ in {} },
        pace: MacSafetyPace
    ) -> SafetyKernel {
        let kernel = SafetyKernel(
            monotonicNowNanoseconds: monotonicNowNanoseconds,
            pointerEffectOutput: MacPointerEffectOutput(
                authority: { pointerActionsSwitch.currentAuthority() },
                currentPointerLocation: parts.currentPointerLocation,
                poster: parts.poster,
                arrivals: parts.arrivals,
                pressWillFollow: pressWillFollow,
                typingIsProtected: parts.secureTypingIsOn
            ),
            hasPermission: { permissionCenter.isGranted },
            refusalLog: MacPointerStepLog.kernelRefusal
        )
        kernel.setProtectedInputProbe(parts.secureTypingIsOn)
        kernel.setKeyStateProbe(parts.keyIsDown)
        let mouseWatch = MacMouseWatch(parts.mouseMonitors) { [weak kernel] in kernel?.mouseWasMoved() }
        kernel.setDragObserver { mouseWatch.itemMoves($0) }
        // The safety checks run often while a session is open.
        kernel.setRuntimeHeartbeatExposureObserver { pace.set($0) }
        return kernel
    }
}
