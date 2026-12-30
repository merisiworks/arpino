import Foundation

// What the runtime needs to know about the front window. The Mac part of Arpino answers.

public enum RuntimeWindowFailure: Error, Equatable, Sendable {
    /// There is no window in front, or the app does not say where it is.
    case unavailable
    /// The window lies on two displays, and a grid cannot.
    case spanningDisplays
    /// The window has no room for a grid. Quick Mode still opens in it.
    case tooSmall
}

/// The front window while a mode is open in it.
public protocol RuntimeWindow: AnyObject, Sendable {
    var geometry: OverlayGeometry { get }
    /// During the search for the front window, another one was in front, or this one was in another place. What the
    /// person has typed since the search began can be meant for what they saw then.
    var isReplacement: Bool { get }
    /// False for good once the window has moved, changed or closed, or another one is in front. This only reads what
    /// Arpino already knows.
    var isCurrent: Bool { get }

    /// Asks macOS and the app whether this window is still in front, and whether a click at this point goes into it.
    /// The kernel asks right before a click and before each step of a drag, on the pointer's queue. The answer can take
    /// a while, but never longer than half a second.
    func isOnTop(at point: DesktopPoint) -> Bool

    /// Nobody needs the window any more.
    func cancel()
}

public protocol RuntimeFrontWindowProviding: AnyObject, Sendable {
    /// Finds the front window. This returns at once. The search ends with `completion` after this time at the latest,
    /// unless it is cancelled before. From then on until the end of the mode, `invalidated` tells that the window has
    /// changed.
    func acquire(
        in displays: DisplaySnapshot,
        within nanoseconds: UInt64,
        invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (Result<any RuntimeWindow, RuntimeWindowFailure>) -> Void
    ) -> any RuntimeCancellation
}
