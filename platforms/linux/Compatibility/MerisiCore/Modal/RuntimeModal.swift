import Foundation

/// Content-free host identity, allocated once for a complete Dialog session.
public struct RuntimeModalContext: Equatable, Sendable {
    public let session, statusUI, display, desktop, capability, configuration, presentationOwner: UInt64
    public init(session: UInt64, statusUI: UInt64, display: UInt64, desktop: UInt64,
                capability: UInt64, configuration: UInt64, presentationOwner: UInt64) {
        self.session = session; self.statusUI = statusUI; self.display = display
        self.desktop = desktop; self.capability = capability; self.configuration = configuration
        self.presentationOwner = presentationOwner
    }
}

public enum RuntimeModalInvalidation: Sendable { case contextChanged, semanticUnavailable, secureInput }

public protocol RuntimeModalProviding: AnyObject, Sendable {
    /// Establishes native observation before returning an immutable context.
    /// The independent window authority must identify the same process/bounds.
    func begin(context: RuntimeModalContext, bounds: DesktopRect,
               configuration: RuntimeModalConfiguration,
               window: any RuntimeWindowSessionAuthorizing,
               invalidated: @escaping @Sendable (RuntimeModalInvalidation) -> Void,
               completion: @escaping @Sendable (ModalEnvironment?) -> Void)
    /// Cheap cached values only: no native reads and no runtime callback.
    func environment(session: UInt64) -> ModalEnvironment?
    func scan(_ request: ModalScanRequest, completion: @escaping @Sendable (ModalScanOutcome) -> Void)
    func revalidate(_ request: ModalRevalidationRequest,
                    completion: @escaping @Sendable (ModalRevalidationOutcome) -> Void)
    /// Issued only for the exact successful native observation, after the
    /// reducer creates its <=100ms action intent. Never extends that deadline.
    func submissionCheck(_ intent: ModalPrimaryActionIntent) -> (@Sendable () -> Bool)?
    /// Revoke synchronously before any deferred native disposal. Stamp/session
    /// identity prevents an old callback from disposing newer work.
    func retire(_ stamp: ModalRequestStamp)
    func cancel(session: UInt64)
}

public enum RuntimeDialogCommand: Sendable { case open, refresh, grid }
