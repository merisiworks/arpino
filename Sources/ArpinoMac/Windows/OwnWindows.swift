import AppKit
import ArpinoCore

/// The windows of Arpino itself, such as Settings, that are on the screen and take clicks. The overlay takes none.
enum OwnWindows {
    /// Any thread can ask. Nil if the main thread gives no answer within this many nanoseconds.
    static func frames(within nanoseconds: UInt64) -> [DesktopRect]? {
        MainThread.ask(within: nanoseconds) { MainActor.assumeIsolated { all.compactMap(\.desktopFrame) } }
    }

    /// Their numbers in macOS.
    @MainActor
    static func numbers() -> Set<CGWindowID> { Set(all.compactMap { CGWindowID(exactly: $0.windowNumber) }) }

    @MainActor
    private static var all: [NSWindow] {
        NSApplication.shared.windows.filter { $0.isVisible && !$0.ignoresMouseEvents }
    }
}

extension NSWindow {
    /// Its frame as other apps know it. AppKit measures from the lower left corner of the first display, and
    /// `DesktopRect` from the upper left one.
    var desktopFrame: DesktopRect? {
        NSScreen.screens.first.map {
            DesktopRect(x: frame.minX, y: $0.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
        }
    }
}
