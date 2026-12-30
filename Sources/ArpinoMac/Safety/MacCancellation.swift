import Foundation

/// Ends a timer, an observation or a registration, once. A second `cancel()` does nothing.
final class MacCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var end: (@Sendable () -> Void)?

    init(_ end: @escaping @Sendable () -> Void) { self.end = end }

    func cancel() {
        let end = lock.withLock {
            defer { self.end = nil }
            return self.end
        }
        end?()
    }
}

extension NotificationCenter {
    /// Calls `handler` on the thread that posts, until the result is cancelled. Without a sender, all senders count.
    func observe(_ name: Notification.Name, from sender: AnyObject? = nil,
                 _ handler: @escaping @Sendable (Notification) -> Void) -> MacCancellation {
        if let allProcesses = self as? DistributedNotificationCenter {
            let observer = AnnouncementObserver(handler)
            allProcesses.addObserver(
                observer, selector: #selector(AnnouncementObserver.posted(_:)), name: name, object: sender as? String,
                suspensionBehavior: .deliverImmediately)
            return MacCancellation { allProcesses.removeObserver(observer) }
        }
        // The token is only given back, which is allowed on any thread.
        nonisolated(unsafe) let token = addObserver(forName: name, object: sender, queue: nil, using: handler)
        return MacCancellation { self.removeObserver(token) }
    }
}

/// macOS keeps an announcement to all processes back while an app is not in front, unless the observer asks for it at
/// once. Arpino is almost never in front. Only an observer with a selector can ask for that.
private final class AnnouncementObserver: NSObject, Sendable {
    private let handler: @Sendable (Notification) -> Void

    init(_ handler: @escaping @Sendable (Notification) -> Void) { self.handler = handler }

    @objc func posted(_ notification: Notification) { handler(notification) }
}
