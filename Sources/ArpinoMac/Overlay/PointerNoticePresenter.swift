import AppKit
import ArpinoCore

/// A short notice near the pointer. It is there for two seconds and then fades out. It says why a mode closed without
/// the click, or why none opened. The app shows it only after that is final, so the notice cannot delay or change
/// anything. Only one notice is there at a time.
@MainActor
final class PointerNoticePresenter {
    /// How long the notice is there before it fades out.
    static let visibleSeconds = 2.0
    /// How long it takes to fade out.
    static let fadeSeconds = 0.3
    /// With VoiceOver on, the notice comes this much later. VoiceOver goes back to the app in front when the overlay
    /// closes, and for about 0.2 seconds it overlooks each other window that opens.
    static let pauseForVoiceOver = 0.5
    /// How long VoiceOver gets to read the notice. When the notice goes, VoiceOver stops.
    static let secondsForVoiceOver = 6.0
    /// The distance from the pointer. The notice must not cover it.
    static let pointerOffset = CGSize(width: 16, height: 20)
    /// The smallest distance from the edges of the usable area.
    static let edgeMargin: CGFloat = 8

    struct Screen: Equatable {
        /// The whole display, in AppKit global coordinates.
        let frame: CGRect
        /// The usable area, without the menu bar and the Dock.
        let visibleFrame: CGRect
        let backingScale: CGFloat

        static func connected() -> [Screen] {
            NSScreen.screens.map {
                Screen(frame: $0.frame, visibleFrame: $0.visibleFrame, backingScale: $0.backingScaleFactor)
            }
        }
    }

    private let host: any PointerNoticeHosting
    private let pointer: () -> CGPoint
    private let screens: () -> [Screen]
    private let voiceOverIsOn: () -> Bool
    private let runLater: (Double, DispatchWorkItem) -> Void
    /// Shows the notice that waits, or hides the one that is there. Nil without one.
    private var nextStep: DispatchWorkItem?

    init(
        host: any PointerNoticeHosting = PointerNoticeHost(),
        pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation },
        screens: @escaping () -> [Screen] = Screen.connected,
        voiceOverIsOn: @escaping () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled },
        runLater: @escaping (Double, DispatchWorkItem) -> Void = {
            DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
        }
    ) {
        self.host = host
        self.pointer = pointer
        self.screens = screens
        self.voiceOverIsOn = voiceOverIsOn
        self.runLater = runLater
    }

    /// Shows `text` on the display with the pointer. If the theme has no motion, because of Reduce Motion or because
    /// animations are off, the notice later disappears without a fade.
    func show(_ text: String, theme: VisualTheme) {
        hide()
        if voiceOverIsOn() {
            after(Self.pauseForVoiceOver) { $0.show(text, theme: theme, for: Self.secondsForVoiceOver) }
        } else {
            show(text, theme: theme, for: Self.visibleSeconds)
        }
    }

    private func show(_ text: String, theme: VisualTheme, for seconds: Double) {
        let point = pointer()
        guard let screen = Self.screen(containing: point, in: screens()) else { return }
        let card = Self.makeCard(
            text, theme: theme, scale: screen.backingScale,
            maximumWidth: screen.visibleFrame.width - 2 * Self.edgeMargin)
        guard let frame = Self.placement(size: card.bounds.size, pointer: point, screen: screen) else { return }
        host.show(card, words: text, frame: frame)
        if theme.isAnimated { card.add(Self.makeFade(after: seconds), forKey: "arpino.pointerNotice.fade") }
        after(seconds + (theme.isAnimated ? Self.fadeSeconds : 0)) { $0.hide() }
    }

    private func after(_ seconds: Double, _ step: @escaping @MainActor (PointerNoticePresenter) -> Void) {
        let nextStep = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { if let self { step(self) } }
        }
        self.nextStep = nextStep
        runLater(seconds, nextStep)
    }

    /// Hides the notice at once, without a fade.
    func hide() {
        guard let nextStep else { return }
        nextStep.cancel()
        self.nextStep = nil
        host.hide()
    }

    /// Core Animation plays the fade on its own. After it, the card stays invisible until it is taken away.
    private static func makeFade(after seconds: Double) -> CAAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.toValue = 0
        fade.beginTime = CACurrentMediaTime() + seconds
        fade.duration = fadeSeconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        return fade
    }

    /// The card with the text. Long text takes two lines.
    static func makeCard(_ text: String, theme: VisualTheme, scale: CGFloat, maximumWidth: CGFloat) -> CALayer {
        let card = OverlayStatusText(text: text, theme: theme, scale: scale)
            .makeCard(width: max(40, min(650, maximumWidth - OverlayStatusCard.padding)))
        // Its panel counts from the bottom, and the text of the card from the top.
        card.isGeometryFlipped = true
        return card
    }

    /// The display with the pointer. On an edge between two displays, only one of them is right: the left and the top
    /// edge belong to a display, the right and the bottom edge do not. In AppKit y grows upward, so the pointer in the
    /// top row of the main display has y = maxY. A point on an outer edge, which belongs to no display by this rule,
    /// goes to the display that it touches.
    static func screen(containing point: CGPoint, in screens: [Screen]) -> Screen? {
        screens.first {
            point.x >= $0.frame.minX && point.x < $0.frame.maxX
                && point.y > $0.frame.minY && point.y <= $0.frame.maxY
        } ?? screens.first {
            point.x >= $0.frame.minX && point.x <= $0.frame.maxX
                && point.y >= $0.frame.minY && point.y <= $0.frame.maxY
        }
    }

    /// Below the pointer and to its right. Without room there, above it or to its left. Always inside the usable area.
    /// Nil if the notice does not fit there at all.
    static func placement(size: CGSize, pointer: CGPoint, screen: Screen) -> CGRect? {
        let usable = screen.visibleFrame.insetBy(dx: edgeMargin, dy: edgeMargin)
        guard size.width <= usable.width, size.height <= usable.height else { return nil }
        // In AppKit y grows upward.
        var x = pointer.x + pointerOffset.width
        if x + size.width > usable.maxX { x = pointer.x - pointerOffset.width - size.width }
        var y = pointer.y - pointerOffset.height - size.height
        if y < usable.minY { y = pointer.y + pointerOffset.height }
        x = min(max(x, usable.minX), usable.maxX - size.width)
        y = min(max(y, usable.minY), usable.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

/// The window of the notice. Tests use one that shows nothing.
@MainActor
protocol PointerNoticeHosting: AnyObject {
    func show(_ card: CALayer, words: String, frame: CGRect)
    func hide()
}

/// A panel like that of the overlay, so it takes no key and no click and does not make Arpino the active app. It is
/// made for the first notice.
@MainActor
final class PointerNoticeHost: PointerNoticeHosting {
    private(set) lazy var panel: OverlayPanel = {
        let panel = OverlayPanel(), view = NSView()
        view.wantsLayer = true
        panel.contentView = view
        panel.setAccessibilityLabel("Arpino notice")
        return panel
    }()

    func show(_ card: CALayer, words: String, frame: CGRect) {
        prepare(card, words: words, frame: frame)
        panel.orderFrontRegardless()
    }

    func prepare(_ card: CALayer, words: String, frame: CGRect) {
        panel.contentView?.layer?.sublayers = [card]
        panel.words = words
        panel.setFrame(frame, display: true)
    }

    func hide() {
        panel.orderOut(nil)
        panel.words = nil
        panel.contentView?.layer?.sublayers = nil
    }
}
