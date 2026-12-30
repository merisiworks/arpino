import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// After the first key the dark backdrop goes, and the overlay lies directly on the windows below. Those can be white
/// or black. The marks have a dark edge for that, and every text has a plate of its own. With Increase Contrast in
/// macOS, all of that is solid.
@MainActor
@Suite("The overlay on light and dark windows")
struct OverlayLegibilityTests {
    private let size = CGSize(width: 1_440, height: 900)

    @Test("Every mark stands out on a white window and on a black one", arguments: [false, true])
    func marksStandOut(highContrast: Bool) throws {
        let frames = try Frames(theme: VisualTheme(
            .defaults, macOS: SystemAppearance(highContrast: highContrast, reduceMotion: true)))
        func around(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: frames.point.x + x, y: frames.point.y + y, width: width, height: height)
        }
        let mark = around(-8, -8, 16, 16), insideTheRing = around(-4, -4, 8, 8)
        let button = NormalizedGridRect(x: frames.target.x - 0.05, y: frames.target.y - 0.03, width: 0.1, height: 0.06)
        // Each area holds only the named mark.
        let marks: [(String, OverlayFrame, CGRect)] = [
            ("crosshair", frames.grid(frames.selected), mark),
            ("symbol of a right click", frames.grid(Frames.steps(after: .cycleButton)[3]), insideTheRing),
            ("symbol of a move", frames.grid(Frames.steps(after: .cycleAction)[3]), insideTheRing),
            ("arm of the nudge crosshair", frames.grid(frames.nudged), around(10, -3, 5, 6)),
            ("Free Mode mark", frames.free { _ in }, mark),
            ("Free Mode symbol", frames.free { $0.heldDirections = [.left] }, insideTheRing),
            ("Free Mode drag origin", frames.free { $0.heldButton = .primary; $0.heldDirections = [.left] },
             around(8, -14, 6, 6)),
            ("ring around a found button", frames.grid(frames.selected).with(\.guidance, .init(
                state: .proposed, proposedPoint: frames.target, proposedControl: button, clicksAreOn: true)),
             around(-80, -10, 12, 20)),
        ]
        for (name, frame, area) in marks {
            for background: CGFloat in [0, 1] {
                let shades = try shades(of: frame, on: background, in: area)
                #expect(shades.lightest - shades.darkest > 0.6,
                        "The \(name) on \(background == 1 ? "white" : "black")")
            }
        }
    }

    @Test("The status line has its own dark card when nothing dark lies behind it")
    func statusHasACard() throws {
        let frames = try Frames(theme: VisualTheme(.defaults, macOS: SystemAppearance(reduceMotion: true)))
        let steps = [
            ("row", frames.grid(frames.steps[1])), ("cell", frames.grid(frames.steps[2])),
            ("target", frames.grid(frames.selected)), ("nudge", frames.grid(frames.nudged)),
            ("Free Mode", frames.free { _ in }),
        ]
        for (name, frame) in steps {
            let tree = tree(for: frame)
            let card = try #require(tree.layer(named: OverlayLayerName.statusCard), "\(name)")
            let status = try #require(card.status)
            #expect(card.bounds.contains(status.frame), "\(name)")
            #expect(card.backgroundColor?.alpha == 1)
            #expect(status.foregroundColor == frame.theme.color(.labels).cgColor)
            #expect(CGRect(origin: .zero, size: size).contains(card.frame), "\(name)")
        }
    }

    // MARK: The plates below the texts

    /// A look whose colors all differ, and through which everything below them shines a bit.
    private static let translucent: [SettingsPlace: JSONValue] = [
        "appearance.colors": [
            "backdrop": "#0A1420A0", "border": "#80F0FFD0", "selection": "#20405080", "foundControl": "#90FFC0D0",
            "labels": "#FFFFFFF0", "status": "#E0E8F0F0", "labelPlate": "#00081080", "outline": "#00000AF0",
        ],
        "appearance.highContrast.colors": [
            "backdrop": "#040810A0", "border": "#A0F8FFD8", "selection": "#10283890",
            "labels": "#FFFFF8F8", "status": "#F0F4F8F8", "labelPlate": "#02040890", "outline": "#000008F8",
        ],
    ]

    @Test("Every text of the overlay has an opaque plate, also in a look with translucent colors",
          arguments: [false, true])
    func platesAreOpaque(highContrast: Bool) throws {
        // The opacity of the grid is for a plate and its letters together, so it does not count here.
        let theme = try VisualTheme.with(
            Self.translucent.merging(["appearance.opacity": 1]) { $1 },
            macOS: SystemAppearance(highContrast: highContrast, reduceMotion: true))
        for (name, tree) in try drawings(in: theme) {
            let texts = texts(in: tree)
            #expect(!texts.isEmpty, "\(name)")
            let black = try pixels(of: tree, on: 0), white = try pixels(of: tree, on: 1)
            let width = Int(tree.bounds.width)
            let translucent = texts.filter { text in
                guard let plate = text.superlayer else { return true }
                let middle = tree.convert(
                    plate.bounds.insetBy(dx: plate.bounds.width * 0.3, dy: plate.bounds.height * 0.3), from: plate)
                return (Int(middle.minY)..<Int(middle.maxY.rounded(.up))).contains { row in
                    (Int(middle.minX)..<Int(middle.maxX.rounded(.up))).contains { column in
                        black[row * width + column] != white[row * width + column]
                    }
                }
            }
            #expect(translucent.isEmpty,
                    "\(name): \(Set(translucent.map { $0.shownText ?? "" }).sorted().prefix(3)) of \(texts.count)")
        }
    }

    @Test("Arpino refuses a look in which any text of the overlay has the color of its plate", arguments: [false, true])
    func everyTextIsInTheCheck(highContrast: Bool) throws {
        let appearance = try OverlayAppearance.with(Self.translucent)
        let look = highContrast ? OverlayLook.highContrast : .standard
        let theme = VisualTheme(appearance, macOS: SystemAppearance(highContrast: highContrast, reduceMotion: true))
        func color(_ part: OverlayColor) -> String { appearance.color(of: part, in: look) }
        var pairs: Set<[OverlayColor]> = []
        for (name, tree) in try drawings(in: theme) {
            for text in texts(in: tree) {
                let plate = text.superlayer
                let fill = (plate as? CAShapeLayer)?.fillColor ?? plate?.backgroundColor
                let ink = [.labels, .status, .outline].first { theme.color($0).cgColor == text.foregroundColor }
                let below = [.labelPlate, .selection, .border].first { theme.plate($0).cgColor == fill }
                pairs.insert([
                    try #require(ink, "The text of \(text.shownText ?? "") in \(name)"),
                    try #require(below, "The plate of \(text.shownText ?? "") in \(name)"),
                ])
            }
        }
        #expect(pairs.count == 4)
        let colors: SettingsPlace = highContrast ? "appearance.highContrast.colors" : "appearance.colors"
        for pair in pairs {
            var values = Self.translucent
            values[colors.appending(pair[0].rawValue)] = .string(color(pair[1]))
            #expect(throws: SettingsProblems.self, "\(pair)") { try ArpinoSettings.with(values) }
        }
    }

    // MARK: On every window

    @Test("Only the letters of the grid are translucent. All other texts have at least 4.5 to 1, on every window",
          arguments: Colorway.allCases)
    func textsOverTheGrid(colorway: Colorway) throws {
        let theme = try VisualTheme.with(
            ["appearance.colorway": .string(colorway.rawValue), "appearance.opacity": 0.1],
            macOS: SystemAppearance(reduceMotion: true))
        for (name, tree) in try onScreen(in: theme) {
            let ofTheGrid = tree.layer(named: OverlayLayerName.labels).map(texts(in:)) ?? []
            let others = texts(in: tree).filter { !ofTheGrid.contains($0) }
            #expect(!others.isEmpty, "\(name)")
            for text in others { try expectContrast(4.5, of: text, in: tree, name) }
        }
    }

    @Test("With Increase Contrast every text has at least 7 to 1 on its plate, on every window",
          arguments: Colorway.allCases)
    func textsHaveStrongContrast(colorway: Colorway) throws {
        let theme = try strongTheme(["appearance.colorway": .string(colorway.rawValue)])
        for (name, tree) in try onScreen(in: theme) {
            for text in texts(in: tree) { try expectContrast(7, of: text, in: tree, name) }
        }
    }

    /// Checks a text on its plate over a white, a gray and a black window.
    private func expectContrast(_ least: CGFloat, of text: CATextLayer, in tree: CALayer, _ name: String) throws {
        let plate = try #require(text.superlayer), opacity = opacity(of: plate, in: tree)
        let fill = try #require((plate as? CAShapeLayer)?.fillColor ?? plate.backgroundColor)
        let ink = try #require(text.foregroundColor)
        for window: CGFloat in [0, 0.5, 1] {
            // The window shines through the plate and its letters together.
            func seen(_ color: [CGFloat]) -> [CGFloat] { color.map { $0 * opacity + window * (1 - opacity) } }
            let below = mix(fill, over: [window, window, window]), letters = mix(ink, over: below)
            #expect(contrast(seen(letters), seen(below)) >= least, "\(text.shownText ?? "") in \(name) on \(window)")
        }
    }

    @Test("With Increase Contrast the screen shines only through the backdrop, the chosen region and the glow",
          arguments: Colorway.allCases)
    func onlySurfacesAreTranslucent(colorway: Colorway) throws {
        let theme = try strongTheme(["appearance.colorway": .string(colorway.rawValue), "appearance.opacity": 0.4])
        let surfaces: Set = [OverlayLayerName.backdrop, OverlayLayerName.edgeGlow, OverlayLayerName.selectedRegion]
        for (name, tree) in try onScreen(in: theme) {
            let translucent = visibleLayers(in: tree).filter { layer in
                let shape = layer as? CAShapeLayer, text = layer as? CATextLayer
                let colors = [layer.backgroundColor, shape?.fillColor, shape?.strokeColor, text?.foregroundColor]
                return layer.opacity < 1 || colors.contains { $0.map { $0.alpha < 1 } ?? false }
            }
            #expect(Set(translucent.map { $0.name ?? "a text" }).isSubset(of: surfaces), "\(name)")
            let backdrop = tree.layer(named: OverlayLayerName.backdrop)
            #expect(backdrop == nil || backdrop?.opacity == 0.4, "\(name)")
        }
    }

    @Test("With Increase Contrast a label on a small cell is only as wide as its letter, so that it hides less",
          arguments: [CGSize(width: 1_024, height: 640), CGSize(width: 2_560, height: 1_440)])
    func smallCellsHaveNarrowLabels(display: CGSize) throws {
        for (theme, isNarrow) in [(VisualTheme.defaults, false), (try strongTheme(), true)] {
            let tree = OverlayFrame.grid(after: ["F", "G"], theme: theme).layers(size: display)
            for plate in try #require(tree.layer(named: OverlayLayerName.labels)?.sublayers) {
                let text = try #require(plate.sublayers?.first as? CATextLayer), cell = display.width / 64
                let letter = NSFont.systemFont(ofSize: text.fontSize, weight: .semibold).width(of: text.shownText ?? "")
                #expect(plate.bounds.width >= letter + (isNarrow ? 2 : 0))
                #expect(plate.bounds.width < (isNarrow ? letter + 5 : cell))
                #expect(isNarrow || plate.bounds.width >= cell - 3)
            }
        }
    }

    private func strongTheme(_ values: [SettingsPlace: JSONValue] = [:]) throws -> VisualTheme {
        try .with(values, macOS: SystemAppearance(highContrast: true, reduceMotion: true))
    }

    /// This color over another one, as red, green and blue.
    private func mix(_ color: CGColor, over below: [CGFloat]) -> [CGFloat] {
        zip(color.components ?? [], below).map { $0 * color.alpha + $1 * (1 - color.alpha) }
    }

    /// The contrast as the Web Content Accessibility Guidelines define it.
    private func contrast(_ one: [CGFloat], _ other: [CGFloat]) -> CGFloat {
        func luminance(_ color: [CGFloat]) -> CGFloat {
            let linear = color.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let both = [luminance(one), luminance(other)].sorted()
        return (both[1] + 0.05) / (both[0] + 0.05)
    }

    /// The opacity of a layer together with everything that carries it.
    private func opacity(of layer: CALayer, in tree: CALayer) -> CGFloat {
        CGFloat(layer.opacity) * (layer === tree ? 1 : layer.superlayer.map { opacity(of: $0, in: tree) } ?? 1)
    }

    // MARK: The drawings

    /// Everything with a text as it is on screen, with the opacity of the view that shows it.
    private func onScreen(in theme: VisualTheme) throws -> [(name: String, tree: CALayer)] {
        let shown = try frames(in: theme).map { name, frame in
            let view = OverlayView(size: size)
            view.show(frame, scale: 1)
            return (name, try #require(view.layer))
        }
        return shown + [("the notice", notice(in: theme))]
    }

    /// The overlay with each kind of text that it has.
    private func drawings(in theme: VisualTheme) throws -> [(name: String, tree: CALayer)] {
        try frames(in: theme).map { ($0, tree(for: $1)) } + [("the notice", notice(in: theme))]
    }

    private func notice(in theme: VisualTheme) -> CALayer {
        PointerNoticePresenter.makeCard("Nothing was clicked", theme: theme, scale: 1, maximumWidth: 600)
    }

    private func frames(in theme: VisualTheme) throws -> [(name: String, frame: OverlayFrame)] {
        let frames = try Frames(theme: theme)
        let button = NormalizedGridRect(x: 0.4, y: 0.4, width: 0.1, height: 0.06)
        let hints = [false, true].map { isChosen in
            OverlayQuickHint(
                text: "HT", position: .init(x: isChosen ? 0.6 : 0.3, y: 0.4), selected: isChosen)
        }
        let window = NormalizedGridRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        return [
            ("the preview in Settings", .sample(theme: theme, settings: .defaults)),
            ("the whole grid", frames.grid(frames.steps[0])),
            ("a row", frames.grid(frames.steps[1])),
            ("a cell", frames.grid(frames.steps[2])),
            ("a right click", frames.grid(Frames.steps(after: .cycleButton)[3])),
            ("a nudge", frames.grid(frames.nudged)),
            ("a suggestion", frames.grid(frames.selected).with(\.guidance, .init(
                state: .proposed, proposedPoint: button.center, proposedControl: button, clicksAreOn: true))),
            ("Free Mode", frames.free { $0.heldDirections = [.left] }),
            ("a window", try .inWindow(window, theme: theme)),
            ("Quick Mode", try .inWindow(window, theme: theme).with(
                \.quickMode, .init(statusFragments: [.state("Quick Mode")], hints: hints))),
        ]
    }

    private func visibleLayers(in tree: CALayer) -> [CALayer] {
        tree.isHidden ? [] : [tree] + (tree.sublayers ?? []).flatMap(visibleLayers(in:))
    }

    /// The texts that are visible in this tree.
    private func texts(in tree: CALayer) -> [CATextLayer] { visibleLayers(in: tree).compactMap { $0 as? CATextLayer } }

    /// The tree on a plain background, in shades of gray and with one pixel for each point.
    private func pixels(of tree: CALayer, on background: CGFloat) throws -> [UInt8] {
        let width = Int(tree.bounds.width), height = Int(tree.bounds.height)
        var pixels = [UInt8](repeating: 0, count: width * height)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: background, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // The first row of the picture is the top of the tree.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        tree.render(in: context)
        context.flush()
        return pixels
    }

    // MARK: Pictures

    private func tree(for frame: OverlayFrame) -> CALayer {
        frame.layers(size: size)
    }

    /// The darkest and the lightest shade that the overlay shows in `area` over a plain background.
    private func shades(
        of frame: OverlayFrame, on background: CGFloat, in area: CGRect
    ) throws -> (darkest: CGFloat, lightest: CGFloat) {
        let scale = 2.0
        let width = Int(area.width * scale), height = Int(area.height * scale)
        var pixels = [UInt8](repeating: 0, count: width * height)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: background, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // The tree measures from the top left, the picture from the bottom left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        let tree = tree(for: frame)
        drawEdgesAsShapes(in: tree)
        tree.render(in: context)
        context.flush()
        return (CGFloat(pixels.min() ?? 0) / 255, CGFloat(pixels.max() ?? 0) / 255)
    }

    /// The dark edge of a mark is a shadow without blur, and `render(in:)` leaves shadows out. As a shape below its
    /// mark, the edge looks the same.
    private func drawEdgesAsShapes(in layer: CALayer) {
        for mark in layer.sublayers ?? [] {
            drawEdgesAsShapes(in: mark)
            guard mark.shadowOpacity > 0, let path = mark.shadowPath else { continue }
            #expect(mark.shadowRadius == 0 && mark.shadowOffset == .zero)
            let edge = CAShapeLayer()
            edge.bounds = mark.bounds
            edge.position = mark.position
            edge.path = path
            edge.fillColor = mark.shadowColor
            edge.opacity = mark.shadowOpacity
            layer.insertSublayer(edge, below: mark)
        }
    }
}

/// The steps of one aim on a display, with their overlay frames.
@MainActor
private struct Frames {
    let theme: VisualTheme
    /// The full grid, a row, a cell and a target.
    let steps: [GridSnapshot]
    /// A nudge at the same target.
    let nudged: GridSnapshot
    /// The chosen target, as a share of the display and in points from its top left.
    let target: NormalizedGridPoint
    let point: CGPoint

    var selected: GridSnapshot { steps[3] }

    init(theme: VisualTheme) throws {
        self.theme = theme
        var engine = GridEngine()
        steps = Self.steps(of: &engine)
        nudged = engine.beginNudge().snapshot
        target = try #require(steps[3].reticle)
        point = CGPoint(x: target.x * 1_440, y: target.y * 900)
    }

    /// The full grid, a row, a cell and a target.
    private static func steps(of engine: inout GridEngine) -> [GridSnapshot] {
        [engine.snapshot] + ["F", "G", "D"].map { engine.handle(.selectionKey($0)).snapshot }
    }

    /// The same steps with another action.
    static func steps(after change: GridEvent) -> [GridSnapshot] {
        var engine = GridEngine()
        _ = engine.handle(change)
        return steps(of: &engine)
    }

    func grid(_ step: GridSnapshot, freeMode: OverlayFreeMode? = nil) -> OverlayFrame {
        .grid(step, freeMode: freeMode, theme: theme, pointerEffects: true)
    }

    func free(_ hold: (inout FreeModeHeldKeys) -> Void) -> OverlayFrame {
        var keys = FreeModeHeldKeys()
        hold(&keys)
        return grid(.fullGrid, freeMode: OverlayFreeMode(keys, origin: target))
    }
}
