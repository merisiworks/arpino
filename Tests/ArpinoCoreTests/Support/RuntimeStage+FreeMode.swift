@testable import ArpinoCore

// What the tests of Free Mode share.

extension RuntimeSettings {
    /// Free Mode without its slow start. In each step of 10 milliseconds, the pointer moves 6 points and a page scrolls
    /// 6 pixels.
    static let steady = try! testing(["freeMode.easeInMilliseconds": 0])
}

extension RuntimeStage {
    /// Time passes and the app reports to the kernel as usual, but every timer is late.
    func advanceWithoutTimers(by duration: Duration) {
        let end = clock.value + duration.nanoseconds
        while clock.value < end {
            clock.update { $0 = min(end, $0 + Duration.milliseconds(100).nanoseconds) }
            runtime.renewSafetyHeartbeat()
        }
    }

    /// A key goes down or up in the middle of something else, for example in a hook. Nothing waits for what follows.
    @discardableResult
    func meanwhile(_ event: KeyEvent) -> KeyRouting {
        heldKeys.update { held in
            if event.phase == .down { held.insert(event.physicalKey) } else { held.remove(event.physicalKey) }
        }
        return runtime.handleKey(event)
    }

    /// Keys that go down and up one after the other in the middle of something else.
    func typeMeanwhile(_ keys: String...) {
        for key in keys {
            meanwhile(.down(key))
            meanwhile(.up(key))
        }
    }

    /// The key goes up, and macOS tells nobody. Only a direct read of the keyboard finds out.
    func hideRelease(of key: String) { heldKeys.update { _ = $0.remove(key) } }

    /// The key goes down, and macOS tells nobody.
    func hidePress(of key: String) { heldKeys.update { _ = $0.insert(key) } }

    /// What a test puts here runs while macOS is asked whether this key is down. The answer is from before that.
    func duringRead(of key: String) -> Hook {
        let hook = Hook()
        kernel.setKeyStateProbe { [heldKeys] in
            let isDown = heldKeys.value.contains($0)
            if $0 == key { hook.pass() }
            return isDown
        }
        return hook
    }
}
