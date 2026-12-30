import AppKit
import ArpinoCore
import SwiftUI

/// A small overlay with the look that a person tries, drawn by the code of the real one.
struct OverlayPreview: NSViewRepresentable {
    let settings: ArpinoSettings
    let keyboardLayout: KeyLegend
    let macOS: SystemAppearance

    func makeNSView(context: Context) -> OverlayPreviewView { OverlayPreviewView() }

    func updateNSView(_ view: OverlayPreviewView, context: Context) { view.show(self) }
}

/// The preview plays the opening of the grid once after a change of the colorway, the animations or the edge glow. Any
/// other change only draws it again, and an opening that is under way goes on.
@MainActor
final class OverlayPreviewView: NSView {
    private struct Opening: Equatable {
        let colorway: Colorway
        let isAnimated: Bool
        let hasEdgeGlow: Bool
    }

    // As in the real overlay. Otherwise the letters would be upside down.
    override var isFlipped: Bool { true }

    private(set) var shown: OverlayFrame?
    private var keyboardLayout: KeyLegend?
    private var opening: Opening?
    private var playsOpening = false
    /// When the chosen square lights up: at first, and with each opening.
    private var start = CACurrentMediaTime()
    /// Nil without a motion.
    private(set) var running: OverlayOpening?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Preview of the overlay")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Arpino makes its views in code.") }

    func show(_ preview: OverlayPreview) {
        let theme = VisualTheme(preview.settings.appearance, macOS: preview.macOS)
        let frame = OverlayFrame.sample(theme: theme, settings: preview.settings.runtime)
        guard frame != shown || preview.keyboardLayout != keyboardLayout else { return }
        let new = Opening(colorway: preview.settings.appearance.colorway, isAnimated: theme.isAnimated,
                          hasEdgeGlow: theme.hasEdgeGlow)
        if let opening, opening != new { playsOpening = true }
        (shown, keyboardLayout, opening) = (frame, preview.keyboardLayout, new)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let shown else { return }
        if playsOpening { (running, start) = (OverlayOpening(), CACurrentMediaTime()) }
        playsOpening = false
        let drawing = OverlayDrawing(
            of: shown, size: bounds.size, scale: window?.backingScaleFactor ?? 2, start: start)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer = drawing.root
        // Without animations, the preview is at rest at once.
        if !drawing.opensWithMotion || running?.isOver == true { running = nil }
        // The layers are new, but an opening that is under way goes on where it was.
        running?.fadeIn(drawing.root)
        running?.unfold(drawing)
        CATransaction.commit()
    }
}
