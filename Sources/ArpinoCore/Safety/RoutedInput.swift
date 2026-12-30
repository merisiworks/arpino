import Foundation

// The runtime prepares a step on another thread than the one that reads the keys. So just before the step posts, the
// kernel looks at every key that came in since.

/// The kinds of input that can change what a prepared step should do. A key that closes the mode is none of them,
/// because nothing of a closed mode is posted.
enum RoutedInputClass: CaseIterable, Sendable {
    /// A change of the held movement or speed keys.
    case motion
    /// A press of a mouse-button key or of the drag key.
    case button
    /// A change of the direction in which the held scroll keys point, or of the held speed keys.
    case scroll
}

/// Numbers the input of the kinds above. The kernel takes a new number under its lock before anything handles the
/// input.
///
/// A prepared step remembers the number at which it was prepared, and its last check refuses it if a kind that matters
/// came later. So a key counts at once, even while its handler still has work to do. The lines of a scroll key remember
/// the number of that key.
struct RoutedInputRevisions: Sendable {
    private(set) var current: UInt64 = 0
    private var last: [RoutedInputClass: UInt64] = [:]

    mutating func record(_ input: RoutedInputClass) {
        current &+= 1
        last[input] = current
    }

    func routed(_ classes: Set<RoutedInputClass>, since revision: UInt64) -> Bool {
        classes.contains { (last[$0] ?? 0) > revision }
    }
}

/// The steps of Free Mode, and the input that refuses each. Such a step is then left out, and the mode goes on.
///
/// Nothing else is here. A key that goes to the app in front also takes back a click whose button is not down yet, but
/// the runtime does that, because it ends the mode with it.
enum FreeModeStep: Sendable {
    /// A move of the pointer or of a drag with held keys.
    case motionStep
    /// A scroll step in pixels, for the direction of the held scroll keys.
    case pixelStep
    /// A scroll step in lines. It belongs to presses that have come already, so no scroll key takes it back.
    case lineStep

    /// Nil if the request is none of these.
    init?(_ request: PointerEffectRequest) {
        guard request.completionPolicy == .continueFreeModeSession else { return nil }
        self = switch request.plan {
        case .scrollOnly: .pixelStep
        case .lineScrollOnly: .lineStep
        case .moveOnly, .click, .moveAndClick: .motionStep
        }
    }

    var refusedBy: Set<RoutedInputClass> {
        switch self {
        case .motionStep: [.motion]
        case .pixelStep: [.button, .scroll]
        case .lineStep: [.button]
        }
    }
}
