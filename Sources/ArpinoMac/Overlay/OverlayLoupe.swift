import ArpinoCore
import QuartzCore

/// Decides when the loupe is open and which picture it shows. `OverlayDrawing` draws it. The loupe only changes what a
/// person sees. It never changes a target, a position of the grid or where a click lands.
///
/// **One loupe for each choice.** A choice is one cell of one grid, however often it is drawn. Its loupe opens with the
/// first picture. It closes when the person picks a small cell or goes back, or when the overlay hides. If the person
/// then chooses the cell again, that is a new choice. The loupe also closes as soon as `mayStayOpen` is false, or when
/// no picture comes. Then this choice gets no loupe again.
///
/// **Pictures.** Each one shows only the area below the loupe. The first one is taken after the grid with the chosen
/// cell has come on screen. Then Arpino takes a new one a few times a second and keeps it in memory only: here and in
/// the layers on screen. When the loupe closes, none is left. Without a picture, the overlay looks as usual.
@MainActor
public final class OverlayLoupe {
    /// The pause between a picture and the request for the next one.
    static let pauseBetweenPictures = Duration.milliseconds(300)
    /// How old a picture may get, counted from its request.
    static let longestAge = Duration.milliseconds(900)
    /// The loupe closes after this time, so that Arpino does not take pictures forever if the person walks away.
    static let longestTime = Duration.seconds(30)

    /// The chosen cell.
    private struct Choice: Equatable {
        let geometry: OverlayGeometry
        let cell: NormalizedGridRect
    }

    private let magnification: @MainActor () -> Double?
    private let capture: any ScreenRegionCapturing
    private let isProtected: @MainActor () -> Bool
    private let now: @MainActor () -> ContinuousClock.Instant
    private let pause: @Sendable (Duration) async -> Void
    /// Draws the frame again after a change here. The view of the overlay sets it.
    var redraw: @MainActor () -> Void = {}
    /// Says if the runtime has hidden the frame with this number. That counts at once, although the overlay goes only
    /// with a later turn of the main thread. The presenter sets it.
    var hasEnded: @MainActor (_ generation: UInt64) -> Bool = { _ in false }

    /// The number of the last frame.
    private var generation: UInt64 = 0
    /// Nil while no cell is chosen.
    private var choice: Choice?
    /// What the drawing shows. Nil if the loupe of this choice has closed or never opened.
    private var shown: OverlayDrawing.Loupe?
    /// When the loupe closes, unless a newer picture comes first.
    private var closesAt = ContinuousClock.now
    /// When it closes in any case.
    private var endsAt = ContinuousClock.now
    private var pictures: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    /// `magnification` is nil unless the loupe is on and macOS allows pictures of the screen. It must never open the
    /// dialog that asks for that permission.
    public convenience init(
        magnification: @escaping @MainActor () -> Double?, capture: any ScreenRegionCapturing
    ) {
        // The same rule as for keys: the person has logged in, this session has the screen, the display is awake, and
        // nothing is locked.
        self.init(magnification: magnification, capture: capture, isProtected: {
            MacSecureInputNotice.isActiveNow() || !MacRuntimeSessionReadiness.current()
        })
    }

    /// `isProtected` is true while no picture may be taken or shown: a password field has the keyboard, the screen is
    /// locked, or another user is at the Mac. The clock also runs while the Mac sleeps, so a picture from before the
    /// sleep is too old.
    init(
        magnification: @escaping @MainActor () -> Double?,
        capture: any ScreenRegionCapturing,
        isProtected: @escaping @MainActor () -> Bool,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.magnification = magnification
        self.capture = capture
        self.isProtected = isProtected
        self.now = now
        self.pause = pause
    }

    /// What the loupe adds to a drawing of this frame. The view asks before each drawing.
    func view(of frame: OverlayFrame, size: CGSize) -> OverlayDrawing.Loupe? {
        // A new grid can come before the main thread has hidden the one before. It gets nothing from that one.
        if hasEnded(generation) { hide() }
        let chosen = frame.content == .grid(.cellSelected)
            ? frame.visiblePart.map { Choice(geometry: frame.geometry, cell: $0) } : nil
        generation = frame.presentationGeneration
        if chosen != choice {
            close()
            choice = chosen
            if let chosen { open(for: chosen, size: size) }
        } else if !mayStayOpen {
            close()
        }
        return shown
    }

    /// The overlay is hidden.
    func hide() {
        close()
        choice = nil
    }

    private func open(for choice: Choice, size: CGSize) {
        // The grid of a window has none.
        guard choice.geometry.scope == .display, let magnification = magnification(), !isProtected() else { return }
        let display = CGRect(origin: .zero, size: size)
        // Nobody could see a part of the loupe behind the camera housing.
        let top = choice.geometry.cameraHousing(in: size)?.maxY ?? 0
        shown = OverlayDrawing.Loupe(plan: OverlayLoupePlan(
            cell: choice.cell.frame(in: display), area: display.divided(atDistance: top, from: .minYEdge).remainder,
            magnification: magnification))
        endsAt = now() + Self.longestTime
        closeAfterPicture(requestedAt: now())
    }

    // MARK: Pictures

    /// This drawing is on the screen. The pictures of its loupe begin, unless they come already.
    func didAppear(in drawing: OverlayDrawing) {
        guard let plan = shown?.plan, pictures == nil else { return }
        let display = drawing.frame.geometry.display.id, size = drawing.root.bounds.size, scale = drawing.scale
        pictures = Task {
            // The task is canceled as soon as another choice begins.
            let mayGoOn = { [self] in mayStayOpen && !Task.isCancelled }
            while mayGoOn() {
                let requested = now()
                let picture = await capture.picture(
                    of: plan.source, onDisplay: display, size: size, scale: scale, while: mayGoOn)
                guard let picture, now() < requested + Self.longestAge, mayGoOn() else { break }
                if shown?.picture == nil { shown?.openedAt = CACurrentMediaTime() }
                shown?.picture = picture
                closeAfterPicture(requestedAt: requested)
                redraw()
                await pause(Self.pauseBetweenPictures)
            }
            closeAndRedraw()
        }
    }

    /// The one check. It stands before the lookup of the display, before each picture, before a picture is shown, and
    /// before each drawing.
    private var mayStayOpen: Bool {
        shown != nil && !hasEnded(generation) && now() < closesAt && magnification() != nil && !isProtected()
    }

    /// A picture that was requested at this time is on screen. It must not stay there when it is too old.
    private func closeAfterPicture(requestedAt requested: ContinuousClock.Instant) {
        closesAt = min(requested + Self.longestAge, endsAt)
        timer?.cancel()
        timer = Task {
            await pause(now().duration(to: closesAt))
            closeAndRedraw()
        }
    }

    private func closeAndRedraw() {
        guard !Task.isCancelled, shown != nil else { return }
        close()
        redraw()
    }

    private func close() {
        shown = nil
        pictures?.cancel()
        pictures = nil
        timer?.cancel()
    }
}
