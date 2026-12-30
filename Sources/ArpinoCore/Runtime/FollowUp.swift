/// What a change leaves to do when the lock is free again. The overlay, the status handler and a new search can call
/// back into the runtime, so nobody calls them under the lock.
struct FollowUp {
    /// Hides the overlay. The number is higher than that of every frame before, so none of them can come back.
    var hide: UInt64?
    var status: PreparedStatus?
    var frame: OverlayFrame?
    /// Runs after the rest, in this order.
    var work: [() -> Void] = []

    /// Nothing to do now, because something is still on its way. Its end goes on from here.
    static var wait: FollowUp { FollowUp() }

    /// Adds work that belongs to the new frame. If the session ended instead, there is no frame and nothing is added.
    func afterFrame(_ work: @escaping () -> Void) -> FollowUp {
        guard frame != nil else { return self }
        var copy = self
        copy.work.append(work)
        return copy
    }
}

extension AppRuntime {
    /// Changes the state under the lock, then does what the change leaves to do. False if there was nothing to change.
    @discardableResult
    func change(_ body: () -> FollowUp?) -> Bool {
        let (followUp, inputWaits) = lock.withLock { (body(), !waiting.isEmpty) }
        carryOut(followUp)
        if inputWaits { performWaitingInput() }
        return followUp != nil
    }

    func carryOut(_ followUp: FollowUp?) {
        guard let followUp else { return }
        if let number = followUp.hide { overlayPresenter.hide(generation: number) }
        if let status = followUp.status { publishStatus(status) }
        if let frame = followUp.frame {
            overlayPresenter.present(frame) { [weak self] in self?.presentationCompleted($0) }
        }
        for work in followUp.work { work() }
    }
}
