// While macOS protects typing, for example of a password, no mode opens and no step is posted. Only a release still is.
extension SafetyKernel {
    /// Installs the question to macOS.
    public func setProtectedInputProbe(_ probe: @escaping @Sendable () -> Bool) {
        lock.withLock { protectedInputIsActive = probe }
    }

    /// Asked before a down, a move or a scroll is posted. A yes refuses the step, and that ends the session.
    ///
    /// macOS answers in less than a microsecond, so the runtime can ask this for every key.
    func typingIsProtected() -> Bool {
        lock.withLock { protectedInputIsActive }?() ?? false
    }
}
