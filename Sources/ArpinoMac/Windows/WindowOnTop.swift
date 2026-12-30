import AppKit
import ArpinoCore

/// A window that macOS itself names, whatever its app says. Arpino reads its number, to which app it belongs, how high
/// it lies and where it is. It never reads a title or what a window shows.
struct WindowOnTop {
    /// macOS gives each window a number of its own.
    let number: Int
    let process: pid_t
    /// See `FrontWindow.canBe`.
    let frame: DesktopRect

    /// The window that gets a click at this point. Nil if none is there, or if macOS does not say it.
    ///
    /// The frames of the windows do not tell it. A visible Dock has a window as large as the display, and so has a
    /// notification. Other programs draw a border or the pressed keys on the whole screen. Clicks go through all of
    /// them, and through the overlay of Arpino. macOS knows this best, because it brings each click to its window.
    @MainActor
    static func at(_ point: DesktopPoint) -> Self? {
        // AppKit measures from the lower left corner of the first display, and `DesktopPoint` from the upper left one.
        guard let display = NSScreen.screens.first?.frame else { return nil }
        let number = NSWindow.windowNumber(
            at: NSPoint(x: point.x, y: display.maxY - point.y), belowWindowWithWindowNumber: 0)
        guard number > 0 else { return nil }
        // A menu of Arpino itself lies in another window, and macOS lists only that one.
        if let own = NSApplication.shared.window(withWindowNumber: number) {
            return own.desktopFrame.map { Self(number: number, process: getpid(), frame: $0) }
        }
        return facts(.optionIncludingWindow, CGWindowID(number)).first.flatMap(Self.init)
    }

    /// The same, for any thread. Nil also if the main thread gives no answer within this many nanoseconds.
    static func at(_ point: DesktopPoint, within nanoseconds: UInt64) -> Self? {
        MainThread.ask(within: nanoseconds) { MainActor.assumeIsolated { at(point) } }
    }

    /// All windows on the screen, from the front to the back. This usually takes less than half a millisecond.
    static func all() -> [Self] { facts(.optionOnScreenOnly, kCGNullWindowID).compactMap(Self.init) }

    /// The window that was opened last on the level of menus. Most of them are menus, but not all.
    static func onMenuLevel() -> Self? {
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        // The windows come from the front to the back.
        return facts([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID).lazy
            .filter { $0[kCGWindowLayer as String] as? Int == level }.compactMap(Self.init).first
    }

    private static func facts(_ option: CGWindowListOption, _ window: CGWindowID) -> [[String: Any]] {
        CGWindowListCopyWindowInfo(option, window) as? [[String: Any]] ?? []
    }
}

extension WindowOnTop {
    private init?(_ facts: [String: Any]) {
        guard let number = facts[kCGWindowNumber as String] as? Int,
              let process = facts[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = facts[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        self.init(number: number, process: process, frame: DesktopRect(
            x: frame.minX, y: frame.minY, width: frame.width, height: frame.height))
    }
}
