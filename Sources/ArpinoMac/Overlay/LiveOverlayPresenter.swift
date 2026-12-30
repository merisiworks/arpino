import AppKit
import ArpinoCore

/// Shows the frames that the runtime sends, each on the display that it was made for.
///
/// This is the way of a frame to the screen. The runtime calls `present` from any thread. The work then waits for the
/// main thread, and by then a newer request may have come in. `OverlayGenerationGate` decides which request still
/// counts. The host gives the frame to the `OverlayView` in its panel, and the view draws it as an `OverlayDrawing`.
/// Then the panel comes to the front, and the runtime learns that the frame is there.
public final class LiveOverlayPresenter: OverlayPresenting, @unchecked Sendable {
    private let generationGate = OverlayGenerationGate()
    private let displays: @MainActor () -> [OverlayDisplay]
    private let makeHost: @MainActor (OverlayLoupe?) -> any OverlayHosting
    /// Made for the first frame. All later frames use the same one.
    @MainActor private var host: (any OverlayHosting)?
    private let pointerNotice: PointerNoticePresenter
    /// Shows the chosen cell larger. The app sets it before the first frame.
    @MainActor public var loupe: OverlayLoupe? {
        didSet { loupe?.hasEnded = { [generationGate] in generationGate.hasEnded($0) } }
    }
    /// Getting Started learns each frame after it is on the screen, and nil when the overlay goes. It changes nothing.
    @MainActor public var frameObserver: ((OverlayFrame?) -> Void)?

    @MainActor
    public convenience init() {
        self.init(displays: OverlayDisplay.connected)
    }

    @MainActor
    init(
        displays: @escaping @MainActor () -> [OverlayDisplay],
        makeHost: @escaping @MainActor (OverlayLoupe?) -> any OverlayHosting = OverlayHost.init,
        pointerNotice: PointerNoticePresenter? = nil
    ) {
        self.displays = displays
        self.makeHost = makeHost
        self.pointerNotice = pointerNotice ?? PointerNoticePresenter()
    }

    // MARK: Frames

    public func present(
        _ frame: OverlayFrame,
        completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void
    ) {
        let generation = frame.presentationGeneration
        guard generationGate.acceptsFrame(generation) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generationGate.isCurrentFrame(generation) else { return }
            // The next grid or mode replaces a notice at once.
            self.hidePointerNotice()
            let host = self.draw(frame)
            // Drawing takes a moment. If a newer request has come meanwhile, it is next on the main queue, and it
            // replaces or removes what is drawn here.
            guard self.generationGate.isCurrentFrame(generation) else { return }
            if let host {
                host.show()
                self.frameObserver?(frame)
                completion(.presented(generation: generation))
            } else {
                self.clear()
                completion(.unavailable(generation: generation))
            }
        }
    }

    /// Draws the frame for its display. Nil if this frame may not be shown, or if its display has changed since the
    /// frame was made.
    @MainActor
    private func draw(_ frame: OverlayFrame) -> (any OverlayHosting)? {
        // A password field can become active at any moment. So `mayBeShown` is asked at the start, just before the
        // frame is drawn, and again just before it becomes visible.
        guard frame.mayBeShown, let display = displays().display(of: frame) else { return nil }
        let host = host ?? makeHost(loupe)
        self.host = host
        guard frame.mayBeShown else { return nil }
        host.prepare(frame, on: display)
        return frame.mayBeShown ? host : nil
    }

    public func hide(generation: UInt64) {
        generationGate.noteHide(generation)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generationGate.isCurrentHide(generation) else { return }
            self.clear()
        }
    }

    @MainActor
    private func clear() {
        host?.hide()
        frameObserver?(nil)
    }

    // MARK: The notice near the pointer

    /// Shows `text` near the pointer for a short time and replaces a notice that is there. The app calls this only
    /// after the mode that the text explains has closed.
    @MainActor
    public func showPointerNotice(_ text: String, theme: VisualTheme) { pointerNotice.show(text, theme: theme) }

    @MainActor
    public func hidePointerNotice() { pointerNotice.hide() }
}

private extension OverlayFrame {
    /// False for a frame with the results of a search by name while a password field is active.
    var mayBeShown: Bool { quickMode?.mayBeShown ?? true }
}

/// What the presenter needs from the panel that shows the overlay. Tests use a host without a panel.
@MainActor
protocol OverlayHosting: AnyObject {
    /// Draws a frame on a display.
    func prepare(_ frame: OverlayFrame, on display: OverlayDisplay)
    /// Puts the panel in front, with the frame that `prepare` has drawn.
    func show()
    func hide()
}

@MainActor
final class OverlayHost: OverlayHosting {
    let panel = OverlayPanel()
    private let view: OverlayView

    init(loupe: OverlayLoupe?) {
        view = OverlayView(loupe: loupe)
        panel.contentView = view
    }

    func prepare(_ frame: OverlayFrame, on display: OverlayDisplay) {
        panel.setFrame(display.panelFrame, display: true)
        panel.words = frame.spokenText
        view.draw(frame, scale: display.scaleFactor, pointer: display.place(of: NSEvent.mouseLocation))
    }

    func show() {
        panel.orderFrontRegardless()
        view.didAppear()
    }

    func hide() {
        panel.orderOut(nil)
        panel.words = nil
        view.clear()
    }
}

/// Decides which request may change the screen. The runtime gives each frame and each hide a number that only grows,
/// its generation. The newest request counts, and a hide also ends every frame with its number or a lower one.
final class OverlayGenerationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: UInt64 = 0
    private var hiddenThrough: UInt64 = 0

    /// Notes a new frame. False if a hide has already ended it.
    func acceptsFrame(_ generation: UInt64) -> Bool {
        lock.withLock {
            guard generation > hiddenThrough else { return false }
            latest = max(latest, generation)
            return true
        }
    }

    func noteHide(_ generation: UInt64) {
        lock.withLock {
            hiddenThrough = max(hiddenThrough, generation)
            latest = max(latest, generation)
        }
    }

    func isCurrentFrame(_ generation: UInt64) -> Bool {
        lock.withLock { generation == latest && generation > hiddenThrough }
    }

    func isCurrentHide(_ generation: UInt64) -> Bool {
        lock.withLock { generation == latest && generation <= hiddenThrough }
    }

    /// True as soon as a hide has ended this frame, also while the frame is still on the screen.
    func hasEnded(_ generation: UInt64) -> Bool { lock.withLock { generation <= hiddenThrough } }
}
