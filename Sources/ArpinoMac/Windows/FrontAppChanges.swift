import AppKit
import ArpinoCore

/// Says that another app has come to the front, unless a click of Arpino has brought it there.
///
/// A click on a window behind others brings its app to the front. That must not take back the next click, which can
/// follow very soon. So before each press, Arpino asks macOS which app will get it. If just that app is the next one to
/// come to the front, the click explains it. Everything else is a change that nobody has asked Arpino for.
public final class FrontAppChanges: @unchecked Sendable {
    /// How long a click explains such a change. On a busy Mac, an app needs some tenths of a second to come forward.
    private static let longestWay: UInt64 = 1_000_000_000
    /// So long, a press waits for the answer of macOS.
    private static let longestQuestion: UInt64 = 50_000_000

    private let center: NotificationCenter
    private let name: Notification.Name
    /// The app that a notification is about.
    private let process: @Sendable (Notification) -> pid_t?
    /// The app that gets a click at a point. The answer may take this many nanoseconds.
    private let processOnTop: @Sendable (DesktopPoint, _ nanoseconds: UInt64) -> pid_t?
    private let now: @Sendable () -> UInt64

    /// A press of Arpino that macOS has.
    private struct Click {
        /// The app that gets it.
        let process: pid_t
        let time: UInt64
    }

    private let lock = NSLock()
    private var observation: MacCancellation?
    /// In the order of the presses.
    private var clicks: [Click] = []

    public convenience init() {
        self.init(
            center: NSWorkspace.shared.notificationCenter, name: NSWorkspace.didActivateApplicationNotification,
            process: {
                ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            })
    }

    init(
        center: NotificationCenter, name: Notification.Name, process: @escaping @Sendable (Notification) -> pid_t?,
        processOnTop: @escaping @Sendable (DesktopPoint, UInt64) -> pid_t? = {
            WindowOnTop.at($0, within: $1)?.process
        },
        now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
    ) {
        self.center = center
        self.name = name
        self.process = process
        self.processOnTop = processOnTop
        self.now = now
    }

    deinit { observation?.cancel() }

    public func start(_ appChanged: @escaping @Sendable () -> Void) {
        stop()
        let observation = center.observe(name) { [weak self, process] notification in
            if self?.comesFromAClick(process(notification)) == false { appChanged() }
        }
        lock.withLock { self.observation = observation }
    }

    public func stop() {
        let last = lock.withLock {
            defer { observation = nil }
            return observation
        }
        last?.cancel()
    }

    /// Arpino is about to press a button of the mouse here. This waits for the answer of macOS, because after the press
    /// the click can have opened something else there. Without an answer, the click explains nothing.
    ///
    /// - Returns: To be called as soon as macOS has the press.
    func pressWillFollow(at point: DesktopPoint) -> @Sendable () -> Void {
        guard let process = processOnTop(point, Self.longestQuestion) else { return {} }
        return { [self] in
            let time = now()
            lock.withLock {
                clicks.removeAll { time - $0.time > Self.longestWay }
                clicks.append(Click(process: process, time: time))
            }
        }
    }

    /// Each click explains only one change, and only the next one. The apps come forward in the order of the clicks. So
    /// a click before that one has changed nothing, and it never will.
    private func comesFromAClick(_ process: pid_t?) -> Bool {
        lock.withLock {
            let time = now()
            let click = clicks.firstIndex { $0.process == process && time - $0.time <= Self.longestWay }
            clicks.removeFirst(click.map { $0 + 1 } ?? clicks.count)
            return click != nil
        }
    }
}
