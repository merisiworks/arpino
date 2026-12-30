/// Shows the frames of the runtime. Frames and hides are numbered together: once a number has come, nothing with a
/// lower number counts any more. The runtime calls from any thread and never waits for an answer.
public protocol OverlayPresenting: AnyObject, Sendable {
    /// Shows a frame in place of the one before it. There is no answer if something newer has overtaken it.
    func present(_ frame: OverlayFrame, completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void)

    /// Hides the overlay, and every frame up to this number that has not appeared yet.
    func hide(generation: UInt64)
}

public enum OverlayPresentationOutcome: Equatable, Sendable {
    case presented(generation: UInt64)
    /// For example because its display is gone.
    case unavailable(generation: UInt64)

    public var generation: UInt64 {
        switch self {
        case .presented(let generation), .unavailable(let generation): generation
        }
    }
}
