import AppKit
@testable import ArpinoCore
import Testing
@testable import ArpinoMac

/// The cells and their labels, the target with its action, and the colors.
@Suite("The drawing of the grid")
@MainActor
struct OverlayGridDrawingTests {
    private static let still = VisualTheme(.defaults, macOS: SystemAppearance(reduceMotion: true))
    private static let highContrast = VisualTheme(
        .defaults, macOS: SystemAppearance(highContrast: true, reduceMotion: true))

    private func shape(_ name: String, in tree: CALayer) throws -> CAShapeLayer {
        try #require(tree.layer(named: name) as? CAShapeLayer, "\(name)")
    }

    /// Where a line is drawn. Its layer has no size of its own.
    private func place(ofLine name: String, in tree: CALayer) throws -> CGRect {
        try #require(shape(name, in: tree).path, "\(name)").boundingBoxOfPath
    }

    // MARK: The steps

    @Test("Each step draws its part of the grid: every cell, one row, one cell, and then only the target")
    func steps() throws {
        let whole = OverlayFrame.grid().layers()
        #expect(whole.labelCount == 256 && !whole.isAnimated)
        for name in [OverlayLayerName.selectedRegion, OverlayLayerName.subgrid, OverlayLayerName.reticle] {
            #expect(whole.layer(named: name) == nil, "\(name)")
        }

        let row = OverlayFrame.grid(after: ["A"]).layers(), cell = OverlayFrame.grid(after: ["A", "S"]).layers()
        // The mark has the configured size, but it hides no letters of the small cells.
        for (step, chosen, markSize) in [
            (row, CGRect(x: 0, y: 0, width: 1_024, height: 40), 16.0),
            (cell, CGRect(x: 64, y: 0, width: 64, height: 40), 11),
        ] {
            expectRect(try #require(step.layer(named: OverlayLayerName.selectedRegion)).frame, equals: chosen)
            let labels = try #require(step.layer(named: OverlayLayerName.labels)?.sublayers)
            #expect(labels.count == 16 && labels.allSatisfy { chosen.contains($0.frame) })
            let mark = try shape(OverlayLayerName.reticle, in: step)
            #expect(mark.bounds.size == CGSize(width: markSize, height: markSize) && mark.lineWidth == 2)
        }
        #expect(row.layer(named: OverlayLayerName.subgrid) == nil)
        expectRect(
            try place(ofLine: OverlayLayerName.subgrid, in: cell), equals: CGRect(x: 64, y: 0, width: 64, height: 40))
        #expect(try shape(OverlayLayerName.subgrid, in: cell).lineDashPattern == [4, 3])

        let target = OverlayFrame.grid(after: ["A", "S", "D"]).layers()
        #expect(target.layer(named: OverlayLayerName.grid) == nil)
        #expect(try shape(OverlayLayerName.reticle, in: target).position == CGPoint(x: 104, y: 5))
    }

    @Test("Every step has its status, and only a target has a badge", arguments: [false, true])
    func statusAndBadge(clicks: Bool) throws {
        for keys in [[], ["A"], ["A", "S"], ["A", "S", "D"]] {
            let frame = OverlayFrame.grid(after: keys, pointerEffects: clicks), tree = frame.layers()
            #expect(try #require(tree.status).shownText == frame.visibleStatusText)
            try expectBadge(keys.count == 3 ? "TARGET" : nil, in: tree)
        }
    }

    @Test("Continuous Grid has a dashed frame, and nothing lies over its labels")
    func continuousGrid() throws {
        var engine = GridEngine()
        for event in [GridEvent.cycleButton, .cycleClickCount, .toggleContinuousGrid] { _ = engine.handle(event) }
        let frame = OverlayFrame.grid(engine.snapshot, theme: Self.highContrast), tree = frame.layers()
        #expect(frame.isContinuous)
        let border = try shape(OverlayLayerName.continuousBorder, in: tree)
        #expect(border.strokeColor == frame.theme.color(.border).cgColor && border.lineDashPattern != nil)
        #expect(tree.layer(named: OverlayLayerName.badge) == nil && tree.layer(named: OverlayLayerName.reticle) == nil)
        #expect(try #require(tree.status).shownText == frame.visibleStatusText)

        // The target of a changed action has its symbol, as in the grid that closes.
        let row = OverlayFrame.grid(engine.handle(.selectionKey("A")).snapshot, theme: Self.highContrast)
        #expect(row.isContinuous)
        let symbol = row.layers().layer(named: OverlayLayerName.reticle + ".symbol") as? CATextLayer
        #expect(symbol?.string as? String == "2")
    }

    // MARK: Places

    @Test("The lines and the border reach all four edges of the display")
    func edges() throws {
        for tree in [OverlayFrame.grid().layers(), OverlayFrame.grid(theme: Self.still).layers()] {
            for name in [OverlayLayerName.gridLines, OverlayLayerName.border] {
                expectRect(try place(ofLine: name, in: tree), equals: CGRect(x: 0, y: 0, width: 1_024, height: 640))
            }
        }
    }

    /// One of the two labels is in the upper half and the other in the lower half, so that a mirrored drawing would
    /// show. Core Animation converts every place to the display.
    @Test("The chosen region and the mark lie on the label that was typed, also in a window",
          arguments: [["S", "D"], ["T", "R"]], [nil, NormalizedGridRect(x: 0.2, y: 0.15, width: 0.6, height: 0.7)])
    func chosenLabel(keys: [String], window: NormalizedGridRect?) throws {
        func tree(after keys: [String]) throws -> CALayer {
            let frame = OverlayFrame.grid(after: keys)
            return try (window.map(frame.inWindow) ?? frame).layers()
        }
        func middle(of layer: CALayer?, in tree: CALayer) throws -> CGPoint {
            let layer = try #require(layer), place = layer.convert(layer.bounds, to: tree)
            return CGPoint(x: place.midX, y: place.midY)
        }
        let grid = try tree(after: []), row = try tree(after: Array(keys.prefix(1))), cell = try tree(after: keys)
        let label = try middle(of: grid.allLayers.first {
            $0.name == OverlayLayerName.cellLabel
                && ($0.sublayers?.first as? CATextLayer)?.string as? String == keys.joined()
        }, in: grid)
        let field = try #require(grid.layer(named: OverlayLayerName.window)).frame
        #expect(field.contains(label) && (field == grid.bounds) == (window == nil))
        for name in [OverlayLayerName.selectedRegion, OverlayLayerName.reticle] {
            let inRow = try middle(of: row.layer(named: name), in: row)
            #expect(abs(inRow.y - label.y) < field.height / 32, "\(name) at \(inRow), label at \(label)")
            let inCell = try middle(of: cell.layer(named: name), in: cell)
            #expect(abs(inCell.x - label.x) < field.width / 32 && abs(inCell.y - label.y) < field.height / 32,
                    "\(name) at \(inCell), label at \(label)")
        }
    }

    @Test("In small cells the labels are smaller, and each stays inside its cell")
    func smallCells() throws {
        let frame = OverlayFrame.grid(theme: try .with(["appearance.fontSize": 28]))
        let labels = try #require(
            frame.layers(size: CGSize(width: 96, height: 96)).layer(named: OverlayLayerName.labels)?.sublayers)
        #expect(labels.count == frame.layout.cells.count)
        for (cell, label) in zip(frame.layout.cells, labels) {
            #expect(CGRect(x: 6 * cell.column, y: 6 * cell.row, width: 6, height: 6).contains(label.frame))
            #expect(label.masksToBounds)
            let text = try #require(label.sublayers?.first as? CATextLayer)
            #expect(text.frame.minX == 0 && text.frame.width == label.bounds.width)
            // From the top of a capital letter to the bottom of a comma.
            let font = NSFont.systemFont(ofSize: text.fontSize, weight: .semibold)
            let baseline = text.frame.minY + font.ascender
            #expect(baseline - font.capHeight >= 0 && baseline - font.descender <= label.bounds.height)
            #expect(text.fontSize > 0 && text.fontSize * 2 <= label.bounds.width)
        }
    }

    @Test("Every letter of the grid is large enough to read, and its plate has room for it", arguments: [
        CGSize(width: 1_024, height: 640), CGSize(width: 1_440, height: 900), CGSize(width: 900, height: 1_440),
        CGSize(width: 5_120, height: 1_440),
    ])
    func lettersOnDisplays(size: CGSize) throws {
        for keys in [[], ["A"], ["A", "S"]] {
            try expectReadableLetters(in: OverlayFrame.grid(after: keys, theme: Self.still).layers(size: size))
        }
    }

    @Test("The same is true in every window that is large enough for a grid",
          arguments: [37.0, 45, 80, 120, 140, 230, 700], [37.0, 45, 80, 84, 90, 104, 140, 500])
    func lettersInWindows(width: Double, height: Double) throws {
        let window = DesktopRect(x: 300, y: 100, width: width, height: height)
        for keys in [[], ["A"], ["A", "A"]] {
            try expectReadableLetters(
                in: overWindow(window, after: keys).layers(size: CGSize(width: 1_200, height: 900)))
        }
    }

    private func expectReadableLetters(
        in tree: CALayer, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let labels = try #require(
            tree.layer(named: OverlayLayerName.labels)?.sublayers, sourceLocation: sourceLocation)
        for label in labels {
            let text = try #require(label.sublayers?.first as? CATextLayer, sourceLocation: sourceLocation)
            let letters = try #require(text.string as? String, sourceLocation: sourceLocation)
            let font = NSFont.systemFont(ofSize: text.fontSize, weight: .semibold)
            let shape = CTLineGetBoundsWithOptions(
                CTLineCreateWithAttributedString(NSAttributedString(string: letters, attributes: [.font: font])),
                .useGlyphPathBounds)
            #expect(font.pointSize >= 5.9 && font.capHeight + 2 <= label.bounds.height
                && shape.width <= label.bounds.width,
                    "\(letters): \(font.pointSize) points in \(label.bounds.size)", sourceLocation: sourceLocation)
        }
    }

    /// With an odd number of columns, a cell lies there.
    @Test("The mark lies in the middle of a row, and no label below it",
          arguments: [37.0, 44, 60, 80, 112, 150, 225, 380, 820, 900, 1_200], [1, 2] as [CGFloat])
    func markInARow(width: Double, scale: CGFloat) throws {
        let window = DesktopRect(x: 0, y: 100, width: width, height: 300)
        let tree = try overWindow(window, after: ["S"]).layers(size: CGSize(width: 1_200, height: 900), scale: scale)
        let row = try #require(tree.layer(named: OverlayLayerName.selectedRegion)).frame
        let mark = try shape(OverlayLayerName.reticle, in: tree).frame
        let labels = try #require(tree.layer(named: OverlayLayerName.labels)?.sublayers).map(\.frame)
        #expect(abs(mark.midX - row.midX) <= 0.5 && labels.count == max(1, Int((width / 75).rounded())))
        #expect(labels.allSatisfy { row.contains($0) && !$0.intersects(mark) && $0.width <= 42 })
        #expect(zip(labels, labels.dropFirst()).allSatisfy { $0.maxX < $1.minX })
        // Between two pixels, a plate and its letter look soft.
        #expect(labels.flatMap { [$0.minX * scale, $0.width * scale] }.allSatisfy { $0 == $0.rounded() })
        try expectReadableLetters(in: tree)
        #expect(tree.allLayers.compactMap { ($0 as? CATextLayer)?.fontSize }.allSatisfy { $0 >= 9 })
    }

    @Test("A large mark has its size as long as there is room between the letters")
    func largeMark() throws {
        let theme = try VisualTheme.with(["appearance.markSize": 40])
        for (keys, size) in [(["A"], 40.0), (["A", "S"], 16), (["A", "S", "D"], 40)] {
            let tree = OverlayFrame.grid(after: keys, theme: theme).layers(size: .oneDisplay)
            #expect(try shape(OverlayLayerName.reticle, in: tree).bounds.size == CGSize(width: size, height: size))
        }
    }

    @Test("With the thickest lines too, every mark is visible, and so are the arms of a nudge",
          arguments: [6.0, 16, 64])
    func thickLines(markSize: Double) throws {
        let theme = try VisualTheme.with([
            "appearance.markSize": JSONValue(markSize), "appearance.markLineWidth": 10,
        ])
        for window in [DesktopRect(x: 300, y: 100, width: 37, height: 37),
                       DesktopRect(x: 0, y: 0, width: 1_200, height: 900)] {
            for (count, isMove) in (0...3).flatMap({ [($0, false), ($0, true)] }) {
                var engine = GridEngine(gridResolution: GridResolution(for: try geometry(window)))
                if isMove { _ = engine.handle(.cycleAction) }
                for _ in 0..<count { _ = engine.handle(.selectionKey("A")) }
                _ = engine.beginNudge()
                let frame = try overWindow(window, engine.snapshot).with(\.theme, theme)
                let tree = OverlayDrawing(of: frame, size: CGSize(width: 1_200, height: 900), scale: 2).root

                // A ring without any room for its line has no place at all, and then nothing of the mark is drawn.
                let mark = try shape(OverlayLayerName.reticle, in: tree)
                let ring = try #require(mark.path).boundingBoxOfPath
                #expect(mark.bounds.contains(ring) && ring.width > mark.bounds.width / 2, "\(ring)")
                #expect(mark.lineWidth > 0 && mark.lineWidth <= mark.bounds.width / 4)
                var ends: [CGFloat] = []
                try #require(shape(OverlayLayerName.nudgeCrosshair, in: tree).path).applyWithBlock {
                    let end = $0.pointee.points[0]
                    ends.append(max(abs(end.x), abs(end.y)))
                }
                #expect(ends.count == 8)
                for arm in stride(from: 0, to: ends.count, by: 2) { #expect(ends[arm + 1] - ends[arm] >= 8) }
            }
        }
    }

    @Test("The mark hides no letter of a chosen row or cell, in the smallest window and on the largest display",
          arguments: [6.0, 16, 64])
    func markHidesNoLetter(markSize: Double) throws {
        let theme = try VisualTheme.with(["appearance.markSize": JSONValue(markSize)])
        let windows = [37.0, 44, 60, 75, 112, 113, 150, 225, 380].flatMap { width in
            [37.0, 45, 60, 300].map { DesktopRect(x: 300, y: 100, width: width, height: $0) }
        }
        for keys in [["A"], ["A", "A"]] {
            for window in windows {
                let frame = try overWindow(window, after: keys).with(\.theme, theme)
                try expectNoLetterBelowTheMark(
                    OverlayDrawing(of: frame, size: CGSize(width: 1_200, height: 900), scale: 2))
            }
            for size in [(1_024, 640), (1_440, 900), (900, 1_440), (5_120, 1_440)] {
                try expectNoLetterBelowTheMark(OverlayDrawing(
                    of: .grid(after: keys, theme: theme), size: CGSize(width: size.0, height: size.1), scale: 2))
            }
        }
    }

    /// Draws the letters only where the mark with its dark edge lies, with 4 pixels for a point in each direction.
    private func expectNoLetterBelowTheMark(
        _ drawing: OverlayDrawing, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let mark = try shape(OverlayLayerName.reticle, in: drawing.window)
        let edge = try #require(mark.shadowPath), labels = try #require(drawing.labels.sublayers)
        let scale: CGFloat = 4, side = Int(ceil(edge.boundingBoxOfPath.width * scale))
        var pixels = [UInt8](repeating: 0, count: side * side)
        let context = try #require(CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.translateBy(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
        context.scaleBy(x: scale, y: scale)
        context.addPath(edge)
        context.clip()
        context.translateBy(x: -mark.position.x, y: -mark.position.y)
        for plate in labels {
            plate.backgroundColor = nil
            plate.borderWidth = 0
            try #require(plate.sublayers?.first as? CATextLayer).foregroundColor = .white
        }
        drawing.labels.render(in: context)
        context.flush()
        // In the narrowest cells they touch, by less than a quarter of a point.
        let hidden = pixels.count { $0 > 127 }
        #expect(hidden < 4, "\(hidden) pixels, \(drawing.frame.stage) in \(drawing.labelCell(in: drawing.field))",
                sourceLocation: sourceLocation)
    }

    // MARK: The target and its action

    @Test("The target shows a symbol and a color for every action but a plain click")
    func actions() throws {
        let expectations: [
            (actionCycles: Int, buttonCycles: Int, action: PointerAction, symbol: String?, OverlayColor)
        ] = [
            (0, 0, .primaryClick, nil, .clickMark),
            (0, 1, .click(.secondary, .one), "2", .otherButtonMark),
            (0, 2, .click(.middle, .one), "3", .otherButtonMark),
            (0, 3, .click(.back, .one), "‹", .otherButtonMark),
            (0, 4, .click(.forward, .one), "›", .otherButtonMark),
            (1, 0, .move, "M", .moveMark),
        ]
        let theme = Self.highContrast
        for (actionCycles, buttonCycles, action, expected, color) in expectations {
            var engine = GridEngine()
            for _ in 0..<actionCycles { _ = engine.handle(.cycleAction) }
            for _ in 0..<buttonCycles { _ = engine.handle(.cycleButton) }
            let frame = OverlayFrame.grid(engine.handle(.selectionKey("A")).snapshot, theme: theme)
            #expect(frame.action == action)
            let tree = frame.layers(), mark = try shape(OverlayLayerName.reticle, in: tree)
            #expect(mark.strokeColor == theme.color(color).cgColor && !tree.isAnimated)
            let symbol = tree.layer(named: OverlayLayerName.reticle + ".symbol") as? CATextLayer
            #expect(symbol?.string as? String == expected)
            guard let symbol else { continue }
            #expect(symbol.foregroundColor == theme.color(.labels).cgColor)
            #expect(mark.fillColor == theme.plate(.labelPlate).cgColor)
            // The loupe moves the mark by its layer, and the symbol must follow.
            #expect(symbol.superlayer === mark)
        }
    }

    @Test("A nudge has a crosshair around its mark, and a badge that says whether letting go of the key acts")
    func nudge() throws {
        var engine = GridEngine.nudging()
        let frame = OverlayFrame.grid(engine.nudgeRight(), theme: Self.still), tree = frame.layers()
        #expect(frame.content == .nudge)
        try expectBadge("TARGET", in: tree)
        try expectBadge("RELEASE TO ACT", in: frame.with(\.releaseActs, true).layers())
        #expect(try shape(OverlayLayerName.reticle, in: tree).strokeColor == frame.theme.color(.clickMark).cgColor)
        #expect(try shape(OverlayLayerName.nudgeCrosshair, in: tree).strokeColor == frame.theme.color(.border).cgColor)
        #expect(tree.layer(named: OverlayLayerName.reticle + ".symbol") == nil && !tree.isAnimated)
    }

    @Test("A nudge keeps the symbol and the color of its action, and the arms of the crosshair lie below the symbol")
    func nudgeWithAnAction() throws {
        let frame = OverlayFrame.grid(GridEngine.nudging(after: [.cycleAction]).snapshot, theme: Self.highContrast)
        #expect(frame.content == .nudge && frame.action == .move)
        let tree = frame.layers(), color = frame.theme.color(.moveMark).cgColor
        let mark = try shape(OverlayLayerName.reticle, in: tree)
        let crosshair = try shape(OverlayLayerName.nudgeCrosshair, in: tree)
        #expect(mark.strokeColor == color && crosshair.strokeColor == color)
        #expect((mark.sublayers?.first as? CATextLayer)?.string as? String == "M")
        let order = tree.allLayers.filter { $0 === mark || $0 === crosshair }
        #expect(order == [crosshair, mark])
    }

    // MARK: Colors

    @Test("The text of the badge is dark, also with more contrast")
    func badge() throws {
        for (highContrast, background, text) in [(false, "#22D3EE", "#020617"), (true, "#00E5FF", "#000000")] {
            let theme = VisualTheme(.defaults, macOS: SystemAppearance(highContrast: highContrast))
            let tree = OverlayFrame.grid(after: ["A", "S", "D"], theme: theme).layers()
            let badge = try #require(tree.layer(named: OverlayLayerName.badge))
            try expectColor(badge.backgroundColor, equals: background)
            try expectColor((badge.sublayers?.first as? CATextLayer)?.foregroundColor, equals: text)
        }
    }

    @Test("The colors follow macOS: less transparency, more contrast")
    func appearanceOfMacOS() throws {
        func tree(_ appearance: SystemAppearance) -> CALayer {
            OverlayFrame.grid(after: ["A", "S"], theme: VisualTheme(.defaults, macOS: appearance)).layers()
        }
        let standard = tree(SystemAppearance()), opaque = tree(SystemAppearance(reduceTransparency: true))
        let highContrast = tree(SystemAppearance(highContrast: true))
        try expectColor(standard.layer(named: OverlayLayerName.backdrop)?.backgroundColor, equals: "#08111AB8")
        try expectColor(opaque.layer(named: OverlayLayerName.backdrop)?.backgroundColor, equals: "#08111AFF")
        try expectColor(standard.layer(named: OverlayLayerName.selectedRegion)?.backgroundColor, equals: "#0E749066")
        try expectColor(shape(OverlayLayerName.subgrid, in: standard).strokeColor, equals: "#94A3B880")
        try expectColor(
            highContrast.layer(named: OverlayLayerName.selectedRegion)?.backgroundColor, equals: "#155E75CC",
            alpha: 0.8 * 0.5)
        try expectColor(shape(OverlayLayerName.subgrid, in: highContrast).strokeColor, equals: "#CBD5E1")
        try expectColor(shape(OverlayLayerName.reticle, in: highContrast).strokeColor, equals: "#F8FAFC")
    }

    @Test("The opacity of the grid changes no single color, because the grid has it as a whole")
    func overallOpacity() throws {
        let look: [SettingsPlace: JSONValue] = [
            "appearance.opacity": 0.5, "appearance.colors.backdrop": "#12345680",
            "appearance.colors.border": "#FFFFFFF0", "appearance.colors.selection": "#FFFFFFF0",
            "appearance.colors.labels": "#000000", "appearance.colors.status": "#000000",
            "appearance.colors.labelPlate": "#FFFFFFF0", "appearance.colors.outline": "#000000",
        ]
        let theme = try VisualTheme.with(look)
        let solid = try VisualTheme.with(look, macOS: SystemAppearance(reduceTransparency: true))
        let whole = OverlayFrame.grid(theme: theme).layers()
        let row = OverlayFrame.grid(after: ["A"], theme: theme).layers()
        #expect([whole, row].allSatisfy { $0.opacity == 1 && $0.layer(named: OverlayLayerName.grid)?.opacity == 0.5 })
        try expectColor(whole.layer(named: OverlayLayerName.backdrop)?.backgroundColor, equals: "#12345680")
        try expectColor(row.layer(named: OverlayLayerName.selectedRegion)?.backgroundColor, equals: "#FFFFFFF0")
        try expectColor(
            OverlayFrame.grid(theme: solid).layers().layer(named: OverlayLayerName.backdrop)?.backgroundColor,
            equals: "#123456FF")
    }

    // MARK: A grid over a window

    /// The grid over a window of a display of 1200 by 900 points.
    private func overWindow(_ bounds: DesktopRect, _ interaction: GridSnapshot = .fullGrid) throws -> OverlayFrame {
        OverlayFrame(presentationGeneration: 1, theme: Self.still, geometry: try geometry(bounds), grid: interaction)
    }

    private func overWindow(_ bounds: DesktopRect, after keys: [String]) throws -> OverlayFrame {
        var engine = GridEngine(gridResolution: GridResolution(for: try geometry(bounds)))
        for key in keys { _ = engine.handle(.selectionKey(key)) }
        return try overWindow(bounds, engine.snapshot)
    }

    private func geometry(_ window: DesktopRect) throws -> OverlayGeometry {
        let display = DisplayDescriptor(id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_200, height: 900))
        return try OverlayGeometry(
            window: 1_001, frame: window, on: DisplaySnapshot(generation: 11, displays: [display]))
    }

    @Test("The grid of a window stays inside it, and its status lies on a card beside it", arguments: [
        DesktopRect(x: 300, y: 200, width: 400, height: 300), DesktopRect(x: 77, y: 91, width: 100, height: 100),
    ])
    func window(bounds: DesktopRect) throws {
        var engine = GridEngine()
        _ = engine.handle(.cycleButton)
        let size = CGSize(width: 1_200, height: 900)
        let place = CGRect(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height)
        let whole = try overWindow(bounds), row = try overWindow(bounds, engine.handle(.selectionKey("A")).snapshot)
        for frame in [whole, row] {
            let tree = frame.layers(size: size)
            let window = try #require(tree.layer(named: OverlayLayerName.window))
            expectRect(window.frame, equals: place)
            #expect(window.masksToBounds && window.bounds == window.frame)
            expectRect(try #require(tree.layer(named: OverlayLayerName.backdrop)).frame, equals: place)
            let labels = try #require(tree.layer(named: OverlayLayerName.labels)?.sublayers)
            #expect(labels.allSatisfy { place.contains($0.frame) })

            let card = try #require(tree.statusCard), status = try #require(card.status)
            #expect(card.superlayer === tree && window.status == nil)
            #expect(tree.bounds.contains(card.frame) && !place.intersects(card.frame))
            #expect(card.backgroundColor == frame.theme.plate(.labelPlate).cgColor)
            #expect(status.shownText == frame.visibleStatusText && status.truncationMode == .none)
            #expect(status.foregroundColor == frame.theme.color(.labels).cgColor)
            #expect(card.bounds.contains(status.frame))
            expectTextFits(status)
        }
        #expect(row.layers(size: size).layer(named: OverlayLayerName.reticle + ".symbol") != nil)

        // The material lies below the grid. Its view counts from the bottom.
        let view = OverlayView(size: size)
        view.draw(whole, scale: 2)
        expectRect(view.material.frame, equals: CGRect(
            x: place.minX, y: size.height - place.maxY, width: place.width, height: place.height))
        expectRect(view.canvas.frame, equals: CGRect(origin: .zero, size: size))
    }
}
