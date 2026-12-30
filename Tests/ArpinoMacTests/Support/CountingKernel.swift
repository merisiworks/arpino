@testable import ArpinoCore

/// The real kernel, without a pointer. It counts how often it heard that the stream of keys has ended.
final class CountingKernel: WrappedSafetyKernel {
    let kernel = SafetyKernel.withoutOutput()
    let disconnects = Locked(0)

    func inputStreamDisconnected() {
        disconnects.increment()
        kernel.inputStreamDisconnected()
    }
}
