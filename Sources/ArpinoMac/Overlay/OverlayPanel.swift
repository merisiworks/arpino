import AppKit

/// The window of the overlay, and of a note near the pointer. It lies above all apps and their menus, in every space.
/// In Mission Control it stays where it is, so that the grid can choose a window there. It takes no key and no click,
/// and never makes Arpino the active app.
@MainActor
final class OverlayPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.assistiveTechHighWindow)))
        collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .fullScreenAuxiliary,
            .ignoresCycle,
        ]
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        setAccessibilityLabel("Arpino overlay")
    }

    /// The text in this window for VoiceOver. VoiceOver goes into a window that lies above all others and reads what is
    /// there. When the window goes, it is back at its place in the app in front.
    var words: String? {
        didSet {
            contentView?.setAccessibilityElement(true)
            contentView?.setAccessibilityRole(.staticText)
            contentView?.setAccessibilityValue(words)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
