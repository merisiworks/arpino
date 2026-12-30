import AppKit
import SwiftUI
import Testing

/// Where the tests write pictures of the app's windows. It comes from the variable `ARPINO_PICTURES`. Without it, the
/// tests that draw them are skipped.
let pictureFolder = ProcessInfo.processInfo.environment["ARPINO_PICTURES"]
    .map { URL(fileURLWithPath: $0, isDirectory: true) }

/// AppKit draws lists and controls fully only in a window that is in front. This one is, outside every display.
@MainActor
private final class OffscreenWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Draws the view as the content of a window in this look of macOS, and writes the picture to the folder. The window is
/// open for `seconds` before that, so that motions can end.
@MainActor
func writePicture(
    _ name: String, of view: some View, size: CGSize, look: NSAppearance.Name, after seconds: TimeInterval = 0.15
) throws {
    let folder = try #require(pictureFolder)
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    let window = OffscreenWindow(
        contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.animationBehavior = .none
    window.appearance = NSAppearance(named: look)
    window.contentView = host
    let left = NSScreen.screens.map(\.frame.minX).min() ?? 0
    window.setFrameOrigin(CGPoint(x: left - window.frame.width - 100, y: 0))
    window.orderFrontRegardless()
    defer { window.close() }
    for _ in 0..<3 {
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds / 3))
    }
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let picture = try #require(bitmap.representation(using: .png, properties: [:]))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try picture.write(to: folder.appending(path: name + ".png"))
}
