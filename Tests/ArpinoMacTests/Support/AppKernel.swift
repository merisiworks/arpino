import Foundation
@testable import ArpinoCore
@testable import ArpinoMac

/// The safety kernel as the app builds it, with the app's own output, mouse watch and switch. Only macOS is a stand-in.
final class AppKernel: Sendable {
    let macPermission = FakePermission()
    let permissions: MacPermissionCenter
    let pointerActions = MacPointerActionsSwitch()
    let kernel: SafetyKernel
    let clock = Locked<UInt64>(1_000_000)
    let mouse: FakeMouse
    let mouseMonitors = FakeMouseMonitors()
    /// What a direct read of the keyboard finds held.
    let heldKeys = Locked<Set<String>>([])
    let secureTypingIsOn = Locked(false)

    init(pointerActionsAreOn: Bool = true, pointer: DesktopPoint = nativePointerTarget,
         pace: MacSafetyPace = MacSafetyPace()) {
        permissions = macPermission.permissionCenter()
        mouse = FakeMouse(pointer: pointer)
        if pointerActionsAreOn { pointerActions.switchOn() }
        pointerActions.update(displaySnapshot: .oneDisplay, capabilityGeneration: 17,
                              hasPermission: true)
        let parts = MacPointerOutputParts(
            currentPointerLocation: { [mouse] in mouse.pointer }, poster: mouse.poster, arrivals: mouse.arrivals,
            mouseMonitors: mouseMonitors.monitors,
            secureTypingIsOn: { [secureTypingIsOn] in secureTypingIsOn.value },
            keyIsDown: { [heldKeys] in heldKeys.value.contains($0) })
        // The app passes no pace and so uses the shared one. A test needs its own, or it would change the pace of other
        // tests.
        kernel = MacSafetyKernelFactory.make(
            permissionCenter: permissions, monotonicNowNanoseconds: { [clock] in clock.value },
            pointerActionsSwitch: pointerActions, pointerOutputParts: parts, pace: pace)
    }

    /// Opens a session on this kernel.
    func session(freeMode: Bool = true) throws -> KernelSession {
        try KernelSession(kernel: kernel, freeMode: freeMode, clock: clock)
    }

    /// What the app tells its runtime.
    var capability: Capability {
        Capability(generation: 17, hasPermission: permissions.isGranted, clicksAreOn: pointerActions.outputIsOpen)
    }

    /// Posts what a cleanup still has to post, and waits for it. True when no button is held after that.
    func everyButtonIsUp() -> Bool {
        kernel.drainPointerCleanupForTests()
        return kernel.pointerButtonCleanupLedgerIsEmpty
    }
}
