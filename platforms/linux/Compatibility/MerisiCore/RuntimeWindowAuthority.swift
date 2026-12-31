import Foundation

public enum RuntimeWindowFailure: Equatable, Sendable {
    case unavailable
    case changed
    case spanningDisplays
    case unsupported
}

/// Cheap, revocable evidence checked again at every final posting boundary.
/// Native reads happen before this value is issued, never on the input tap.
public protocol RuntimeWindowSubmissionAuthorizing: AnyObject, Sendable {
    var isCurrent: Bool { get }
    func invalidate()
}

extension RuntimeWindowSubmissionAuthorizing {
    public func invalidate() {}
}

public protocol RuntimeWindowSessionAuthorizing: AnyObject, Sendable {
    var geometryAuthority: OverlayGeometryAuthority { get }
    var isCurrent: Bool { get }
    /// Pure comparison with the independently captured native window owner.
    func matchesModalScope(processIdentifier: Int32, bounds: DesktopRect) -> Bool
    func prepareSubmission(
        target: DesktopPoint,
        completion: @escaping @Sendable ((any RuntimeWindowSubmissionAuthorizing)?) -> Void
    )
    /// Synchronously revokes proof; native observer disposal may follow later.
    func cancel()
}

public enum RuntimeWindowAcquisition: Sendable {
    case available(any RuntimeWindowSessionAuthorizing)
    case unavailable(RuntimeWindowFailure)
}

/// Dialog may prove an exact focused sheet as well as a native window.
/// Ordinary Window/Quick acquisition keeps its window-only contract.
public enum RuntimeFocusedContainerScope: Equatable, Sendable {
    case window, dialog
}

/// Content-free expectation of the application a user command was invoked
/// over. It is verified against the live frontmost process, never used to
/// choose, activate or look up a replacement target.
public struct RuntimeApplicationIdentity: Equatable, Sendable {
    public let processIdentifier: Int32
    public let launchDate: Date
    public init(processIdentifier: Int32, launchDate: Date) {
        self.processIdentifier = processIdentifier; self.launchDate = launchDate
    }
}

public protocol RuntimeActiveWindowProviding: AnyObject, Sendable {
    func acquire(
        in snapshot: DesktopSpaceSnapshot,
        scope: RuntimeFocusedContainerScope,
        invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (RuntimeWindowAcquisition) -> Void
    ) -> any RuntimeDeadlineCancellation

    /// Window-only acquisition that must refuse unless the expected process
    /// launch is still the frontmost application throughout.
    func acquire(
        in snapshot: DesktopSpaceSnapshot,
        expecting application: RuntimeApplicationIdentity,
        invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (RuntimeWindowAcquisition) -> Void
    ) -> any RuntimeDeadlineCancellation

    /// Returns immediately. Cancellation must also revoke a completed session.
    func acquire(
        in snapshot: DesktopSpaceSnapshot,
        invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (RuntimeWindowAcquisition) -> Void
    ) -> any RuntimeDeadlineCancellation
}

public extension RuntimeWindowSessionAuthorizing {
    func matchesModalScope(processIdentifier: Int32, bounds: DesktopRect) -> Bool { false }
}

public extension RuntimeActiveWindowProviding {
    // Existing providers remain restricted to their established authority.
    func acquire(in snapshot: DesktopSpaceSnapshot, scope: RuntimeFocusedContainerScope,
                 invalidated: @escaping @Sendable () -> Void,
                 completion: @escaping @Sendable (RuntimeWindowAcquisition) -> Void) -> any RuntimeDeadlineCancellation {
        acquire(in: snapshot, invalidated: invalidated, completion: completion)
    }

    // Unsupported expectations refuse; never widen to unconstrained acquisition.
    func acquire(in snapshot: DesktopSpaceSnapshot, expecting application: RuntimeApplicationIdentity,
                 invalidated: @escaping @Sendable () -> Void,
                 completion: @escaping @Sendable (RuntimeWindowAcquisition) -> Void) -> any RuntimeDeadlineCancellation {
        completion(.unavailable(.unsupported))
        return RuntimeRefusedWindowAcquisition()
    }
}

private final class RuntimeRefusedWindowAcquisition: RuntimeDeadlineCancellation, @unchecked Sendable {
    func cancel() {}
}
