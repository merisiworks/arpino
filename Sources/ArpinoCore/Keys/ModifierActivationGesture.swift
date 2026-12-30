/// The keys that can open a mode with a tap.
public enum ActivationGestureModifier: String, CaseIterable, Sendable {
    case rightCommand, rightOption, rightControl, rightShift

    public var name: String {
        switch self {
        case .rightCommand: "Right Command"
        case .rightOption: "Right Option"
        case .rightControl: "Right Control"
        case .rightShift: "Right Shift"
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .rightCommand: "⌘"
        case .rightOption: "⌥"
        case .rightControl: "⌃"
        case .rightShift: "⇧"
        }
    }
}

public enum ActivationGestureTap: CaseIterable, Sendable {
    case singleTap, doubleTap
}

/// One or two taps on a modifier key, while nothing else is pressed.
public struct ModifierActivationGesture: Hashable, Sendable {
    public let modifier: ActivationGestureModifier
    public let tap: ActivationGestureTap

    public init(modifier: ActivationGestureModifier, tap: ActivationGestureTap) {
        self.modifier = modifier
        self.tap = tap
    }

    /// For a sentence that tells someone what to do: "Tap Right Command twice".
    public var instruction: String {
        "Tap \(modifier.name)" + (tap == .doubleTap ? " twice" : "")
    }

    /// For a list: "Double-tap Right Command (⌘)".
    public var label: String {
        "\(tap == .doubleTap ? "Double-tap" : "Single-tap") \(modifier.name) (\(modifier.symbol))"
    }
}
