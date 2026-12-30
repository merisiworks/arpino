/// A key or a mouse button, as macOS numbers it.
public enum OrdinaryInput: Hashable, Sendable {
    case key(UInt16)
    case button(UInt32)
}

/// What one event says about a tap on a modifier key.
public enum ModifierTapEvent: Equatable, Sendable {
    /// One of the keys that can be tapped went down or up. `alone` means that no other modifier key is held.
    case modifier(ActivationGestureModifier, isDown: Bool, alone: Bool)
    case ordinary(OrdinaryInput, isDown: Bool)
    /// Another modifier key, or the scroll wheel.
    case other
}

/// Finds taps on the modifier keys: down and up again, while nothing else is held and nothing else happens.
///
/// It gets every event in the order in which macOS sends them, and it answers at once. So a tap is complete before the
/// next key arrives, however fast that is.
public struct ModifierTapRecognizer: Sendable {
    /// A key that is down for longer is held, not tapped.
    static let longestTapNanoseconds: UInt64 = 350_000_000
    /// Between the first tap and the second press.
    static let longestPauseNanoseconds: UInt64 = 400_000_000
    /// Until a held key repeats, and from one repeat to the next, with the slowest settings of macOS.
    static let longestWaitForARepeatNanoseconds: UInt64 = 2_000_000_000
    /// A mouse button does not repeat. So one that macOS does not show counts for this long.
    static let longestSilenceOfAButtonNanoseconds: UInt64 = 10_000_000_000

    /// What the events say about a key or a button that is down.
    private struct Hold {
        /// macOS has shown it as down, so macOS can also tell when it is up. It cannot tell that of a key that another
        /// program has sent, or has made from another key.
        var canBeRead: Bool
        /// Its press or its last repeat.
        var lastSign: UInt64
    }

    private var held: [OrdinaryInput: Hold] = [:]
    /// The press that can become a tap.
    private var press: (modifier: ActivationGestureModifier, time: UInt64, followsTap: Bool)?
    /// The tap that can become the first of two.
    private var lastTap: (modifier: ActivationGestureModifier, time: UInt64)?

    public init() {}

    /// Returns the tap that this event completes. The second of two taps completes a double tap, and then the count
    /// begins again.
    ///
    /// `isDown` asks macOS whether a key or button is down. macOS can hide a release, for example while a password is
    /// typed.
    public mutating func observe(
        _ event: ModifierTapEvent, at time: UInt64, isDown: (OrdinaryInput) -> Bool
    ) -> ModifierActivationGesture? {
        let press = press, lastTap = lastTap
        self.press = nil
        self.lastTap = nil
        switch event {
        case .ordinary(let input, isDown: true):
            held[input] = Hold(canBeRead: held[input]?.canBeRead == true || isDown(input), lastSign: time)
        case .ordinary(let input, isDown: false): held[input] = nil
        case .other: break
        case .modifier(let modifier, isDown: true, let alone):
            held = held.filter { Self.isStillHeld($0.key, $0.value, at: time, isDown) }
            guard alone, held.isEmpty else { break }
            let followsTap = lastTap.map {
                $0.modifier == modifier && Self.isWithin(Self.longestPauseNanoseconds, from: $0.time, to: time)
            }
            self.press = (modifier, time, followsTap ?? false)
        case .modifier(let modifier, isDown: false, let alone):
            guard alone, let press, press.modifier == modifier,
                  Self.isWithin(Self.longestTapNanoseconds, from: press.time, to: time) else { break }
            if press.followsTap { return ModifierActivationGesture(modifier: modifier, tap: .doubleTap) }
            self.lastTap = (modifier, time)
            return ModifierActivationGesture(modifier: modifier, tap: .singleTap)
        }
        return nil
    }

    /// Whether the person holds a mouse button.
    public func holdsMouseButton(at time: UInt64, isDown: (OrdinaryInput) -> Bool) -> Bool {
        held.contains { input, hold in
            guard case .button = input else { return false }
            return Self.isStillHeld(input, hold, at: time, isDown)
        }
    }

    /// If macOS does not show it, a program has sent it. That can end before it sends the release, so then the press
    /// counts for a while only: a key as long as it can still repeat.
    private static func isStillHeld(
        _ input: OrdinaryInput, _ hold: Hold, at time: UInt64, _ isDown: (OrdinaryInput) -> Bool
    ) -> Bool {
        if hold.canBeRead { return isDown(input) }
        let limit = switch input {
        case .key: longestWaitForARepeatNanoseconds
        case .button: longestSilenceOfAButtonNanoseconds
        }
        return isWithin(limit, from: hold.lastSign, to: time)
    }

    /// False as well if the times are not in order.
    private static func isWithin(_ limit: UInt64, from start: UInt64, to end: UInt64) -> Bool {
        end >= start && end - start <= limit
    }
}
