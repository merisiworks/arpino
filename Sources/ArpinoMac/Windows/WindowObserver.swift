import AppKit
@preconcurrency import ApplicationServices

extension LiveAccessibilityReads {
    func observe(_ window: FrontWindow, _ changed: @escaping @Sendable () -> Void) -> MacCancellation {
        let process = window.process
        let activation = NSWorkspace.shared.notificationCenter
            .observe(NSWorkspace.didActivateApplicationNotification) { notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.processIdentifier != process { changed() }
            }
        // AppKit sends no such report to its own process. A window of Arpino changes only with a click. After a click
        // on a checkbox, Quick Mode can stay open, and then the last look before the next click sees the change.
        let observer = process == getpid() ? nil : WindowObserver(window, application(process), changed)
        return MacCancellation {
            activation.cancel()
            observer?.cancel()
        }
    }
}

/// Listens to the app of a window. The reports arrive on the main thread.
private final class WindowObserver: @unchecked Sendable {
    /// Everything that can change where the window is, and whether it can be seen.
    private static let changes = [
        kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
        kAXUIElementDestroyedNotification, kAXMenuClosedNotification,
    ]
    /// In seconds.
    private static let longestWait: Float = 0.25

    private let observer: AXObserver
    private let changed: @Sendable () -> Void
    private var registrations: [(element: AXUIElement, name: String)] = []

    init?(_ window: FrontWindow, _ application: AXUIElement, _ changed: @escaping @Sendable () -> Void) {
        var observer: AXObserver?
        AXObserverCreate(window.process, { _, _, _, listener in
            if let listener { Unmanaged<WindowObserver>.fromOpaque(listener).takeUnretainedValue().changed() }
        }, &observer)
        guard let observer else { return nil }
        self.observer = observer
        self.changed = changed
        // Released at the end, after the last report.
        let listener = Unmanaged.passRetained(self).toOpaque()
        // Each registration is a message. If the app has just begun to hang, the search for the next window must not
        // wait behind all of them.
        for element in [application, window.element] { AXUIElementSetMessagingTimeout(element, Self.longestWait) }
        for (element, name) in [(application, kAXFocusedWindowChangedNotification)]
            + Self.changes.map({ (window.element, $0) }) {
            let answer = AXObserverAddNotification(observer, element, name as CFString, listener)
            if answer == .success { registrations.append((element, name)) }
            if answer == .cannotComplete { break }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func cancel() {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        // The app can be busy, and nobody waits for this.
        DispatchQueue.global(qos: .utility).async { [self] in
            for (element, name) in registrations { AXObserverRemoveNotification(observer, element, name as CFString) }
            // The main thread can still be in the middle of a report.
            DispatchQueue.main.async { Unmanaged.passUnretained(self).release() }
        }
    }
}
