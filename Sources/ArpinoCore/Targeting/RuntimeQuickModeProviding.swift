import Foundation

/// Finds the controls for Quick Mode, and says whether one is still there when the pointer acts on it. The platform
/// provides it.
///
/// A provider works for one session at a time, and a new session ends the one before. The generations of the sessions
/// only grow.
public protocol RuntimeQuickModeProviding: AnyObject, Sendable {
    /// Finds the controls of the window in front.
    ///
    /// - Parameters:
    ///   - scope: The display of the window.
    ///   - area: Only controls with their point in it get a label. Nil: the whole window.
    ///   - completion: Gets the answer once, also if the search ends early. The runtime finds a place for each label
    ///     in it. That takes a while, so controls must not come on the main thread.
    func discover(sessionGeneration: UInt64, scope: DesktopRect, area: DesktopRect?,
                  completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void)
    /// The questions about a control that has a label. They still work after the end of its session, because Free Mode
    /// can take the control along. The runtime calls this under its lock, so it returns at once.
    func checks(for hint: QuickModeHint) -> TargetChecks
    /// Ends the search and its labels. The runtime calls this under its lock, so it must not wait, ask the app or call
    /// the runtime.
    func cancel(sessionGeneration: UInt64)
}

/// How a search ends. Only `complete` gives labels.
public enum RuntimeQuickModeDiscovery: Equatable, Sendable {
    case complete(QuickModeCatalogRequest)
    /// The window has no control that Quick Mode knows.
    case empty
    /// There are controls, but something covers all of them.
    case noLabelableControls
    /// No control was found, but the search did not see everything.
    case incomplete
    /// There is no front window, or it has changed since the start of the search.
    case windowChanged
    /// Somebody types a password, so no name may be read.
    case typingIsProtected
    /// Nobody waits for the answer anymore.
    case cancelled
}
