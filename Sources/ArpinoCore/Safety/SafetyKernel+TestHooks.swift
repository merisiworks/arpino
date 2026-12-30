#if DEBUG

/// Moments at which a test can run its own code, to bring about a race on purpose. A release build has none of this.
///
/// The kernel calls each hook without its lock.
extension SafetyKernel {
    struct TestHooks {
        /// The output answered a step of a click, a move or a scroll, and the kernel has not recorded that yet.
        var plannedStepResult: (@Sendable (PointerEffectPrimitive, PointerPrimitiveOutputResult) -> Void)?
    }
}

#endif
