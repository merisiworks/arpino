#if DEBUG

/// Moments at which a test can run its own code, to bring about a race on purpose. A release build has none of this.
///
/// The runtime calls each hook without its lock.
extension AppRuntime {
    struct TestHooks {
        /// The next check of the held keys is chosen, and its timer is not set yet.
        var willArmHeldKeyCheck: (@Sendable () -> Void)?
    }

    func runTestHook(_ hook: KeyPath<TestHooks, (@Sendable () -> Void)?>) {
        lock.withLock { testHooks[keyPath: hook] }?()
    }
}

#endif
