import AppKit
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// Where the labels of Quick Mode lie in the drawn overlay, all the way from the controls to the layers. The expected
/// places come from the rectangles of the controls and not from the code that is tested.
@MainActor
@Suite("The places of the Quick Mode labels")
struct QuickModeLabelPlacementTests {
    // The sizes of a label with one key.
    private static let regular = CGSize(width: 24, height: 24)
    private static let small = CGSize(width: 18, height: 16)

    /// The second display, which begins at (1920, 200) and has 1280 by 800 points.
    private static let display = DesktopRect(x: 1_920, y: 200, width: 1_280, height: 800)
    private static let window = DesktopRect(x: 2_080, y: 320, width: 640, height: 400)
    /// The same window in the drawing. Both count from the top, and one point is one point.
    private static let windowInDrawing = CGRect(x: 160, y: 120, width: 640, height: 400)

    /// The overlay for some controls, whose frames count from the top left of the window.
    @MainActor
    private struct Drawing {
        let hints: [QuickModeHint]
        let labels: [OverlayQuickHint]
        let root: CALayer

        func layer(ofLabel index: Int) throws -> CALayer {
            try #require(root.layer(named: OverlayLayerName.quickHint + ".\(index)"))
        }

        /// The place of a label, counted from the top left of the window.
        func place(ofLabel index: Int) throws -> CGRect { try place(of: layer(ofLabel: index)) }

        func place(of layer: CALayer) -> CGRect {
            let window = QuickModeLabelPlacementTests.windowInDrawing
            return layer.convert(layer.bounds, to: root).offsetBy(dx: -window.minX, dy: -window.minY)
        }

        /// The control of a label, counted from the top left of the window.
        func control(ofLabel index: Int) -> CGRect {
            let frame = hints[index].visibleFrame, window = QuickModeLabelPlacementTests.window
            return CGRect(x: frame.x - window.x, y: frame.y - window.y, width: frame.width, height: frame.height)
        }

        /// Where a click for this label lands, counted from the top left of the window.
        func click(ofLabel index: Int) -> CGPoint {
            let point = hints[index].advisoryActionPoint, window = QuickModeLabelPlacementTests.window
            return CGPoint(x: point.x - window.x, y: point.y - window.y)
        }

        /// The lines from labels to their controls, counted from the top left of the window.
        var lines: [CGPath] { root.allLayers.filter { $0.name == OverlayLayerName.quickLine }.compactMap(path(of:)) }

        /// The shape of a line, counted from the top left of the window.
        func path(of line: CALayer) -> CGPath? {
            let window = QuickModeLabelPlacementTests.windowInDrawing
            var toWindow = CGAffineTransform(translationX: -window.minX, y: -window.minY)
            return (line as? CAShapeLayer)?.path?.copy(using: &toWindow)
        }
    }

    /// Draws the labels of all these controls. `chosen` is the control whose label was typed.
    private func draw(
        _ controls: [CGRect], role: TargetControlRole = .button, scale: CGFloat = 1,
        alphabet: QuickModeAlphabet = GridKeyMatrix.defaults.hintAlphabet,
        status: String = "Quick Mode · Type a label", chosen: CGRect? = nil
    ) throws -> Drawing {
        let candidates = controls.enumerated().map { index, control in
            TargetCandidate(
                token: TargetCandidateToken(requestGeneration: 7, ordinal: UInt32(index)), role: role,
                frame: DesktopRect(x: Self.window.x + control.minX, y: Self.window.y + control.minY,
                                   width: control.width, height: control.height))
        }
        let typing = try QuickModeTypingState.begin(
            QuickModeCatalogRequest(sessionGeneration: 1, requestGeneration: 7, scope: Self.window,
                                    candidates: candidates),
            alphabet: alphabet).get()
        let theme = VisualTheme(.defaults, macOS: SystemAppearance(reduceMotion: true))
        let geometry = try OverlayGeometry(window: 7, frame: Self.window, on: DisplaySnapshot(
            generation: 1, displays: [DisplayDescriptor(id: 1, frame: Self.display)]))
        let place = OverlayStatusCard.usualPlace(for: geometry, fontSize: theme.fontSize)
        let layout = try #require(QuickModeLayout(
            of: typing, in: geometry, statusPlace: place, fontSize: theme.fontSize) { _ in [status] })
        let hints = layout.typing.catalog.hints
        #expect(hints.count == controls.count && layout.labels.count == controls.count)
        var labels = layout.labels
        for index in labels.indices {
            let frame = hints[index].visibleFrame
            labels[index].selected = chosen?.origin == CGPoint(x: frame.x - Self.window.x, y: frame.y - Self.window.y)
        }
        let frame = OverlayFrame.grid(theme: theme).with(\.geometry, geometry).with(\.quickMode, .init(
            statusFragments: [.state(status)], hints: labels, statusPlace: layout.statusPlace))
        let root = frame.layers(size: CGSize(width: Self.display.width, height: Self.display.height), scale: scale)
        return Drawing(hints: hints, labels: labels, root: root)
    }

    private func expectClose(
        _ actual: CGPoint, _ expected: CGPoint, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(actual.x - expected.x) < 0.001 && abs(actual.y - expected.y) < 0.001,
                "\(actual) instead of \(expected)", sourceLocation: sourceLocation)
    }

    private func middle(of rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    @Test("Each label lies on the middle of its control, and small on a low list row",
          arguments: [TargetControlRole.button, .selectableItem], [CGFloat(1), 2])
    func labelsLieOnTheirControls(role: TargetControlRole, scale: CGFloat) throws {
        let controls = [CGRect(x: 300, y: 100, width: 40, height: 20), CGRect(x: 300, y: 300, width: 40, height: 20)]
        let drawing = try draw(controls, role: role, scale: scale)
        expectRect(
            try #require(drawing.root.layer(named: OverlayLayerName.window)).frame, equals: Self.windowInDrawing)
        for index in drawing.hints.indices {
            let place = try drawing.place(ofLabel: index), control = drawing.control(ofLabel: index)
            #expect(controls.contains(control))
            #expect(try drawing.layer(ofLabel: index).bounds.size == (role == .button ? Self.regular : Self.small))
            expectClose(middle(of: place), middle(of: control))
            #expect(drawing.click(ofLabel: index) == middle(of: control))
        }
        // The control that is lower on the screen has the lower label.
        let places = try drawing.hints.indices.map { try drawing.place(ofLabel: $0) }.sorted { $0.midY < $1.midY }
        #expect(abs(places[1].midY - places[0].midY - 200) < 0.001)
    }

    @Test("Labels of controls that are close together stay on their controls, and the status covers none of them",
          arguments: [CGFloat(1), 2])
    func labelsShareTheRoom(scale: CGFloat) throws {
        let status = "Quick Mode · Some controls have no label · Type a label"
            + " · Command Option Shift F20 to double-click · Return to confirm · Escape to close"
        let left = CGRect(x: 200, y: 200, width: 20, height: 20), right = left.offsetBy(dx: 22, dy: 0)
        let below = left.offsetBy(dx: 0, dy: 22), alone = CGRect(x: 100, y: 10, width: 40, height: 20)
        let atTheStatus = CGRect(x: 540, y: 350, width: 40, height: 20)
        let drawing = try draw([left, right, below, alone, atTheStatus], scale: scale, status: status)
        let card = try drawing.place(of: #require(drawing.root.layer(named: OverlayLayerName.statusCard)))
        let places = try drawing.hints.indices.map { try drawing.place(ofLabel: $0) }
        for (index, place) in places.enumerated() {
            let control = drawing.control(ofLabel: index)
            #expect(drawing.click(ofLabel: index) == middle(of: control))
            #expect(place.intersects(control) && !place.intersects(card))
            for other in places.indices where other != index {
                #expect(!place.contains(drawing.click(ofLabel: other)))
                #expect(!place.insetBy(dx: -1.99, dy: -1.99).intersects(places[other]))
            }
            let hasRoom = control == alone || control == atTheStatus
            #expect(place.size == (hasRoom ? Self.regular : Self.small))
            if hasRoom { expectClose(middle(of: place), middle(of: control)) }
        }
        #expect(drawing.lines.isEmpty)
    }

    @Test("A label that has no room on its control stands beside it, with a line to the place of the click",
          arguments: [CGFloat(1), 2])
    func labelsBesideTheirControls(scale: CGFloat) throws {
        // Three rows of three tiny buttons. A label is larger than each of them.
        let buttons = (0..<9).map { CGRect(x: 300 + 14 * ($0 % 3), y: 100 + 14 * ($0 / 3), width: 12, height: 12) }
        let drawing = try draw(buttons, scale: scale)
        let away = try drawing.hints.indices.filter {
            try !drawing.place(ofLabel: $0).intersects(drawing.control(ofLabel: $0))
        }
        #expect(!away.isEmpty && drawing.lines.count == away.count)
        for index in away {
            let click = drawing.click(ofLabel: index), label = try drawing.place(ofLabel: index)
            let line = try #require(drawing.lines.first { $0.contains(click) }).boundingBoxOfPath
            #expect(line.intersects(label.insetBy(dx: -0.01, dy: -0.01)))
            #expect(!line.intersects(label.insetBy(dx: 0.01, dy: 0.01)))
            // It is straight. The dot at the click is three points wide.
            #expect(abs(min(line.width, line.height) - 3) < 0.001)
        }
        let content = try #require(drawing.root.layer(named: OverlayLayerName.window)?.sublayers)
        let names = content.map { $0.name ?? "" }
        let firstLabel = try #require(names.firstIndex { $0.hasPrefix(OverlayLayerName.quickHint) })
        #expect(names.lastIndex(of: OverlayLayerName.quickLine).map { $0 < firstLabel } == true)
    }

    @Test("When a label is typed, an outline surrounds its control, and the label does not hide it", arguments: [
        CGSize(width: 180, height: 24), CGSize(width: 28, height: 28), CGSize(width: 14, height: 14),
        CGSize(width: 12, height: 10), CGSize(width: 2, height: 40),
    ])
    func chosenControlHasAnOutline(size: CGSize) throws {
        let chosen = CGRect(origin: CGPoint(x: 300, y: 100), size: size), other = chosen.offsetBy(dx: 0, dy: 100)
        #expect(try draw([chosen, other]).root.layer(named: OverlayLayerName.quickControl) == nil)

        let drawing = try draw([chosen, other], chosen: chosen)
        let outline = try #require(drawing.root.layer(named: OverlayLayerName.quickControl) as? CAShapeLayer)
        #expect(outline.lineWidth == 2 && outline.fillColor == nil)
        let place = try #require(drawing.path(of: outline)).boundingBoxOfPath.insetBy(dx: -1, dy: -1)
        expectRect(place, equals: chosen.insetBy(dx: -4, dy: -4))
        #expect(try !drawing.place(ofLabel: 0).contains(place))
        #expect(outline.strokeColor == VisualTheme.defaults.color(.foundControl).cgColor)
        let layers = try #require(outline.superlayer?.sublayers)
        let order = try [outline, drawing.layer(ofLabel: 0)].map { try #require(layers.firstIndex(of: $0)) }
        #expect(order[0] < order[1])
    }

    @Test("In a dense list, every row has a small label on its middle", arguments: [18.0, 20, 22], [CGFloat(1), 2])
    func denseRowsHaveSmallLabels(rowHeight: Double, scale: CGFloat) throws {
        let rows = (0..<8).map { row in
            CGRect(x: 200, y: 100 - rowHeight / 2 + Double(row) * (rowHeight + 2), width: 200, height: rowHeight)
        }
        let drawing = try draw(rows, role: .selectableItem, scale: scale)
        for index in rows.indices {
            let control = drawing.control(ofLabel: index), place = try drawing.place(ofLabel: index)
            expectClose(drawing.click(ofLabel: index), middle(of: control))
            expectClose(middle(of: place), middle(of: control))
            let label = try drawing.layer(ofLabel: index)
            #expect(label.bounds.size == Self.small)
            #expect((label.sublayers?.first as? CATextLayer)?.fontSize == 11)
        }
    }

    @Test("A row that is lower than 24 points has a small label, and so has any other control lower than 16 points",
          arguments: [15.999, 16, 23.999, 24], [TargetControlRole.selectableItem, .button])
    func lowControlsHaveSmallLabels(height: Double, role: TargetControlRole) throws {
        let drawing = try draw([CGRect(x: 300, y: 100, width: 60, height: height)], role: role)
        let isSmall = height < (role == .selectableItem ? 24 : 16)
        #expect(drawing.hints[0].labelText.count == 1)
        #expect(drawing.labels[0].size == (isSmall ? .small : .regular))
        #expect(try drawing.layer(ofLabel: 0).bounds.size == (isSmall ? Self.small : Self.regular))
    }

    @Test("Labels with two characters, which are the longest, are small in such rows too", arguments: [3, 4])
    func labelsWithTwoCharactersAreSmallToo(count: Int) throws {
        #expect(QuickModeCatalog.maximumLabelLength == 2)
        let twoKeys = QuickModeAlphabet(keys: ["A", "S"])
        let rows = (0..<count).map { CGRect(x: 300, y: 100 + Double($0) * 60, width: 60, height: 20) }
        let drawing = try draw(rows, role: .selectableItem, alphabet: twoKeys)
        #expect(drawing.hints.map(\.labelText.count) == (count == 3 ? [1, 2, 2] : [2, 2, 2, 2]))
        #expect(drawing.labels.allSatisfy { $0.size == .small })
        for (index, hint) in drawing.hints.enumerated() {
            let size = CGSize(width: hint.labelText.count == 1 ? 18 : 24, height: 16)
            #expect(try drawing.layer(ofLabel: index).bounds.size == size)
        }
    }
}
