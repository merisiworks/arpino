import Foundation

/// What the desktop has been given of one keyboard, followed on a descriptor
/// that gets exactly the same: nothing while Arpino has the grab. This is how
/// Arpino knows for certain whether a take left a key down there. Codes are
/// the device's own.
public struct LinuxDesktopView {
    private let read: () -> LinuxKeyRead
    private let held: () -> Set<UInt16>?
    private let now: () -> UInt64
    private let pause: () -> Void
    /// Keys the desktop saw go down and not yet come up, and when.
    private var down: [UInt16: UInt64] = [:]
    public var seenDown: Set<UInt16> { Set(down.keys) }

    /// - Parameters:
    ///   - read: what the desktop was given since the last call.
    ///   - held: what is physically down. Must not lose what waits for `read`.
    ///   - pause: longer than any driver needs from changing a key's state to
    ///     handing the event over.
    public init(
        read: @escaping () -> LinuxKeyRead, held: @escaping () -> Set<UInt16>?,
        now: @escaping () -> UInt64, pause: @escaping () -> Void
    ) {
        (self.read, self.held, self.now, self.pause) = (read, held, now, pause)
    }

    /// Before a take or a give-back: no key is down. Read first, then asked,
    /// so that whatever comes in between shows in `isUntouched`.
    public mutating func isAtRest() -> Bool {
        // While nobody asks, the kernel may have dropped some. With every key
        // up that no longer matters.
        for _ in 0..<8 {
            switch follow().end {
            case .complete: return held()?.isEmpty == true
            case .eventsLost: down = [:]
            case .gone: return false
            }
        }
        return false
    }

    /// Once the grab is effective, any new key seen only by Arpino already
    /// belongs to this session. Returning it now splits a press and release.
    /// A change visible to the desktop, an unfinished driver frame or a
    /// press missing from our own queue still makes us step back.
    public mutating func isUntouched(ownsPresses: (Set<UInt16>) -> Bool) -> Bool {
        guard let keys = held() else { return false }
        let news = follow()
        return news.end == .complete && news.events.isEmpty && (keys.isEmpty || ownsPresses(keys))
    }

    /// After the keyboard went back: completes the release of each key that is
    /// up, whose press the desktop saw and whose release it did not. False when
    /// one may still be stuck. Then this can be called again, and a key the
    /// person presses once more in the meantime comes up by itself.
    public mutating func settle(completing complete: (UInt16) -> Bool) -> Bool {
        let asked = now()
        let held = held()
        var end = follow().end
        // An unplugged keyboard has no key down, for anyone.
        if end == .gone { down = [:]; return true }
        guard let held else { return false }
        if !down.keys.allSatisfy(held.contains) {
            // Its release may only be on its way.
            pause()
            if follow().end != .complete { end = .eventsLost }
        }
        for (code, pressed) in down where pressed < asked && !held.contains(code) {
            // That it was written proves nothing. If another program took the
            // keyboard meanwhile, only that one got it, so the view must show it.
            guard complete(code), follow().end == .complete, down[code] == nil else { return false }
        }
        return end == .complete
    }

    private mutating func follow() -> LinuxKeyRead {
        let read = read()
        for event in read.events where event.value != 2 {
            down[event.code] = event.value == 1 ? event.timeNanoseconds : nil
        }
        return read
    }
}
