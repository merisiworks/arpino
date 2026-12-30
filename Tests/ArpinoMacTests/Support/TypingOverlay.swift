@testable import ArpinoCore
import QuartzCore
import Testing

@testable import ArpinoMac

/// An overlay for tests that press one key after another and look at the drawing in between.
@MainActor
final class TypingOverlay {
    var engine = GridEngine()
    let view: OverlayView
    /// Changes each frame before it is drawn, for example its status.
    var change: (OverlayFrame) -> OverlayFrame = { $0 }

    private let theme: VisualTheme
    private let window: NormalizedGridRect?
    private var generation: UInt64 = 1

    /// With a `window`, the grid covers only that part of the display.
    init(
        uiAnimations: Bool = true, reduceMotion: Bool = false, window: NormalizedGridRect? = nil,
        size: CGSize = CGSize(width: 1_024, height: 640)
    ) throws {
        theme = try .with(
            ["appearance.animations": .boolean(uiAnimations)], macOS: SystemAppearance(reduceMotion: reduceMotion))
        self.window = window
        view = OverlayView(size: size)
    }

    /// The overlay after these keys, each of which was drawn.
    convenience init(typing keys: [String], reduceMotion: Bool = false, window: NormalizedGridRect? = nil) throws {
        try self.init(reduceMotion: reduceMotion, window: window)
        try draw()
        for key in keys { try send(.selectionKey(key)) }
    }

    /// Draws the grid as it is now.
    @discardableResult
    func draw(scale: CGFloat = 2) throws -> OverlayFrame {
        generation += 1
        var frame = OverlayFrame.grid(engine.snapshot, generation: generation, theme: theme)
        if let window { frame = try frame.inWindow(window) }
        frame = change(frame)
        view.show(frame, scale: scale)
        return frame
    }

    /// Handles an event and draws the grid after it.
    @discardableResult
    func send(_ event: GridEvent) throws -> OverlayFrame {
        _ = engine.handle(event)
        return try draw()
    }

    /// Moves the spot of an open nudge and draws the grid after it.
    func nudge(_ direction: Direction, by points: Double) throws {
        let frame = DesktopRect(x: 0, y: 0, width: view.bounds.width, height: view.bounds.height)
        engine.nudge(direction, by: points, in: OverlayGeometry(display: DisplayDescriptor(id: 1, frame: frame)))
        try draw()
    }

    var drawing: OverlayDrawing { view.drawing! }
    /// The visible part of the grid. Nil without a grid.
    var grid: CALayer? { view.grids.first { $0 === drawing.grid } }
    var backdrop: CALayer? { grid?.layer(named: OverlayLayerName.backdrop) }
    /// The grid that fades out below the new one.
    var fading: CALayer? { view.grids.first { $0 !== drawing.grid } }
}
