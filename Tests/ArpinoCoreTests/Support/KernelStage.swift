import Foundation
@testable import ArpinoCore

/// The safety kernel without the runtime, before anything is open. The clock and macOS belong to the test. For a kernel
/// with an open session, see `KernelSession`.
final class KernelStage: Sendable {
    let clock = Locked<UInt64>(1_000_000_000)
    let pointer = FakePointer()
    let hasPermission = Locked(true)
    let secureTypingIsOn = Locked(false)
    /// Runs while the kernel asks macOS whether secure typing is on. The real answer can take a while.
    let duringSecureTypingRead = Hook()
    let settings: RuntimeSettings
    let kernel: SafetyKernel

    init(_ settings: RuntimeSettings = .testing) {
        self.settings = settings
        let clock = clock
        kernel = SafetyKernel(
            monotonicNowNanoseconds: { clock.value }, pointerEffectOutput: pointer,
            hasPermission: { [hasPermission] in hasPermission.value })
        kernel.setProtectedInputProbe { [duringSecureTypingRead, secureTypingIsOn] in
            duringSecureTypingRead.pass()
            return secureTypingIsOn.value
        }
        kernel.start()
        kernel.setKeyMap(.testing(settings: settings))
    }

    /// Opens the grid or Free Mode, ready for clicks and drags.
    func openSession(freeMode: Bool = false) throws -> KernelSession {
        try KernelSession(kernel: kernel, keyMap: .testing(settings: settings), freeMode: freeMode, clock: clock)
    }

    func letPass(_ duration: Duration) { clock.update { $0 += duration.nanoseconds } }
}
