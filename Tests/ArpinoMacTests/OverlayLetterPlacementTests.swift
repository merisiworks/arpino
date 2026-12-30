import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// Where the letters stand in their plates. The tests look at the drawn pixels of an "H" or a "T", because the top and
/// the bottom of these letters are flat.
@MainActor
@Suite("The letters stand in the middle of their plates")
struct OverlayLetterPlacementTests {
    private static let scale: CGFloat = 2

    /// The space that the letters leave free on their plate, in points. `countsFromTheTop` is true for a plate in the
    /// overlay, and false for one that lies in a view as macOS makes it.
    private func space(
        aroundLettersIn plate: CALayer, countsFromTheTop: Bool = true, sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (above: CGFloat, below: CGFloat) {
        let text = try #require(
            plate.sublayers?.lazy.compactMap { $0 as? CATextLayer }.first, sourceLocation: sourceLocation)
        // Only the letters count. White on black, they are easy to tell from their plate.
        text.foregroundColor = .white
        plate.borderWidth = 0
        plate.backgroundColor = .black
        plate.cornerRadius = 0
        let width = Int(plate.bounds.width * Self.scale), height = Int(plate.bounds.height * Self.scale)
        var pixels = [UInt8](repeating: 0, count: width * height)
        let context = try #require(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            sourceLocation: sourceLocation)
        // The picture counts from the bottom.
        if countsFromTheTop { context.translateBy(x: 0, y: CGFloat(height)) }
        context.scaleBy(x: Self.scale, y: countsFromTheTop ? -Self.scale : Self.scale)
        plate.render(in: context)
        context.flush()
        let rows = (0..<height).filter { row in pixels[(row * width)..<((row + 1) * width)].contains { $0 > 127 } }
        let first = try #require(rows.first, "The plate has no letters", sourceLocation: sourceLocation)
        let last = try #require(rows.last, sourceLocation: sourceLocation)
        return (above: CGFloat(first) / Self.scale, below: CGFloat(height - last - 1) / Self.scale)
    }

    /// Plates and letters lie on whole pixels, so half a point is as exact as it gets. The height of a status is a
    /// whole number of points, which can cost a bit more.
    private func expectInTheMiddle(
        _ plate: CALayer?, within tolerance: CGFloat = 0.5, countsFromTheTop: Bool = true, _ comment: Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let space = try space(
            aroundLettersIn: #require(plate, sourceLocation: sourceLocation), countsFromTheTop: countsFromTheTop,
            sourceLocation: sourceLocation)
        #expect(abs(space.above - space.below) / 2 <= tolerance, comment, sourceLocation: sourceLocation)
    }

    private func plate(of label: String, in root: CALayer) -> CALayer? {
        root.allLayers.first {
            $0.name == OverlayLayerName.cellLabel && ($0.sublayers?.first as? CATextLayer)?.string as? String == label
        }
    }

    @Test("The letters of the grid, with font sizes from 6 to 72 points",
          arguments: [6, 11, 14, 28, 72], [CGSize(width: 1_280, height: 800), CGSize(width: 3_440, height: 1_440)])
    func lettersOfTheGrid(fontSize: Double, size: CGSize) throws {
        let theme = try VisualTheme.with(["appearance.fontSize": JSONValue(fontSize)])
        try expectInTheMiddle(plate(of: "HH", in: OverlayFrame.grid(theme: theme).layers(size: size)))
        // The small cells of a chosen cell.
        try expectInTheMiddle(plate(of: "H", in: OverlayFrame.grid(after: ["F", "G"], theme: theme).layers(size: size)))
    }

    @Test("All letters of a row of the grid stand on one line, also a semicolon")
    func lettersShareOneLine() throws {
        let root = OverlayFrame.grid().layers(size: CGSize(width: 1_280, height: 800))
        for row in ["A", "Semicolon", "Y"].map(KeyLegends.name(of:)) {
            let lines = try GridKeyMatrix.defaults.labels.map { column in
                let text = try #require(plate(of: row + column, in: root)?.sublayers?.first)
                return text.convert(text.bounds, to: root).minY
            }
            #expect(Set(lines).count == 1)
        }
    }

    @Test("In the whole grid and in a row, the camera housing of a MacBook hides no letter. No other label moves",
          arguments: [
              DesktopRect(x: 645, y: 0, width: 180, height: 32), DesktopRect(x: 664, y: 0, width: 184, height: 32),
              DesktopRect(x: 762.5, y: 0, width: 185, height: 33.5),
          ], [14, 20])
    func cameraHousing(housing: DesktopRect, fontSize: Double) throws {
        let size = [645: CGSize(width: 1_470, height: 956), 664: CGSize(width: 1_512, height: 982)][housing.x]
            ?? CGSize(width: 1_710, height: 1_107)
        // The place of the display on the desktop does not matter.
        let frame = DesktopRect(x: -300, y: 80, width: size.width, height: size.height)
        let theme = try VisualTheme.with(["appearance.fontSize": JSONValue(fontSize)])
        func labels(_ keys: [String], housing: DesktopRect?) -> [CGRect] {
            let display = DisplayDescriptor(id: 1, frame: frame, cameraHousing: housing.map {
                DesktopRect(x: frame.x + $0.x, y: frame.y + $0.y, width: $0.width, height: $0.height)
            })
            return OverlayFrame.grid(after: keys, theme: theme).with(\.geometry, OverlayGeometry(display: display))
                .layers(size: size).layer(named: OverlayLayerName.labels)?.sublayers?.map(\.frame) ?? []
        }
        let hidden = CGRect(x: housing.x, y: 0, width: housing.width, height: housing.height)
        let letterHeight = NSFont.systemFont(ofSize: fontSize, weight: .semibold).capHeight
        for keys in [[], ["A"]] {
            let usual = labels(keys, housing: nil), places = labels(keys, housing: housing)
            #expect(usual.count == places.count && !usual.isEmpty)
            let moved = zip(usual, places).filter { $0 != $1 }
            #expect(moved.count == 2 && moved.allSatisfy { hidden.intersects($0.0) })
            #expect(moved.allSatisfy { $0.1.midY - letterHeight / 2 > hidden.maxY })
            #expect(places.count(where: hidden.intersects) <= (fontSize > 14 ? 2 : 0))
            // They stay in their cells.
            #expect(moved.allSatisfy { $0.0.minX == $0.1.minX && $0.1.maxY < size.height / 16 })
        }
    }

    @Test("The labels of Quick Mode, in every size")
    func labelsOfQuickMode() throws {
        let hints = [OverlayQuickHint.Size.regular, .small].enumerated().map { index, size in
            OverlayQuickHint(
                text: "HT", position: .init(x: 0.2 + 0.2 * Double(index), y: 0.4), selected: false, size: size)
        }
        let root = try OverlayFrame.inWindow(theme: .defaults)
            .with(\.quickMode, .init(statusFragments: [], hints: hints)).layers()
        for (index, hint) in hints.enumerated() {
            try expectInTheMiddle(root.layer(named: "\(OverlayLayerName.quickHint).\(index)"), "\(hint.size)")
        }
    }

    @Test("The badge")
    func badge() throws {
        let badge = OverlayFrame.grid(after: ["F", "G", "D"]).layers().layer(named: OverlayLayerName.badge)
        #expect((badge?.sublayers?.first as? CATextLayer)?.string as? String == "TARGET")
        try expectInTheMiddle(badge)
    }

    @Test("Letters and plates lie on whole pixels on every display, because between two pixels they look soft",
          arguments: [
              CGSize(width: 1_920, height: 1_080), CGSize(width: 1_512, height: 982), CGSize(width: 1_344, height: 840),
          ], [1, 2] as [CGFloat])
    func lettersLieOnPixels(display: CGSize, scale: CGFloat) throws {
        let hints = [OverlayQuickHint.Size.regular, .small].enumerated().map { index, size in
            OverlayQuickHint(
                text: "HT", position: .init(x: 0.2137 + 0.2 * Double(index), y: 0.4219), selected: false, size: size)
        }
        let quickMode = OverlayQuickModeAnnotation(statusFragments: [.state("Quick Mode")], hints: hints)
        let freeMode = OverlayFreeMode(FreeModeHeldKeys(), origin: .init(x: 0.2137, y: 0.4219))
        let steps = [[], ["F"], ["F", "G"], ["F", "G", "D"]].map { keys in
            ("after \(keys)", OverlayFrame.grid(after: keys, pointerEffects: true).with(\.action, .move))
        }
        let modes = [
            ("in Quick Mode", OverlayFrame.grid().with(\.quickMode, quickMode)),
            ("in Free Mode", OverlayFrame.grid(.fullGrid, freeMode: freeMode)),
        ]
        // This window begins between two pixels.
        let window = NormalizedGridRect(x: 0.10137, y: 0.20319, width: 0.61, height: 0.57)
        let inWindow = try (steps + modes.prefix(1)).map { ("\($0.0), in a window", try $0.1.inWindow(window)) }
        for (step, frame) in steps + modes + inWindow {
            let root = frame.layers(size: display, scale: scale)
            let texts = root.allLayers.compactMap { $0 as? CATextLayer }
            let soft = try texts.filter { text in
                let letters = root.convert(text.bounds, from: text)
                let plate = root.convert(try #require(text.superlayer).bounds, from: text.superlayer)
                return [letters.minX, letters.minY, plate.minX, plate.minY, plate.maxX, plate.maxY]
                    .contains { abs($0 * scale - ($0 * scale).rounded()) > 0.01 }
            }
            #expect(!texts.isEmpty && soft.isEmpty, "\(soft.count) of \(texts.count) texts \(step)")
        }
    }

    @Test("The status, on each of its cards and in one line or two", arguments: [6, 14, 28], ["HTH", "HTH TH · HTH H"])
    func statusOnItsCard(fontSize: Double, words: String) throws {
        let theme = try VisualTheme.with(["appearance.fontSize": JSONValue(fontSize)])
        let text = Array(repeating: words, count: words == "HTH" ? 1 : 12).joined(separator: " · ")
        let status = [OverlayStatusFragment.state(text)]
        let display = CGSize(width: 1_280, height: 800)
        for keys in [[], ["F"], ["F", "G", "D"]] {
            let root = OverlayFrame.grid(after: keys, theme: theme).with(\.dragStatus, status).layers(size: display)
            try expectInTheMiddle(root.layer(named: OverlayLayerName.statusCard), within: 1, "after \(keys)")
        }
        let window = try OverlayFrame.inWindow(.init(x: 0.2, y: 0.3, width: 0.5, height: 0.4), theme: theme)
            .with(\.dragStatus, status).layers(size: display)
        try expectInTheMiddle(window.layer(named: OverlayLayerName.statusCard), within: 1, "beside a window")
        let notice = PointerNoticePresenter.makeCard(text, theme: theme, scale: Self.scale, maximumWidth: 700)
        try expectInTheMiddle(notice, within: 1, countsFromTheTop: false, "the notice")
    }

    @Test("Where the status of the whole grid must shrink, it stays inside its plate, also the tail of a \"y\"",
          arguments: [(14, 608...688), (28, 832...1_088)] as [(Double, ClosedRange<Int>)])
    func shrunkStatus(fontSize: Double, heights: ClosedRange<Int>) throws {
        let theme = try VisualTheme.with(["appearance.fontSize": JSONValue(fontSize)])
        var sizes: Set<CGFloat> = []
        // On each of these displays, the rows have one more point between them.
        for height in heights where height.isMultiple(of: 16) {
            let root = OverlayFrame.grid(theme: theme).with(\.dragStatus, [.state("Type")])
                .layers(size: CGSize(width: 1_024, height: height))
            let plate = try #require(root.layer(named: OverlayLayerName.statusCard))
            let text = try #require(plate.status)
            sizes.insert(text.fontSize)
            let space = try space(aroundLettersIn: plate)
            #expect(space.above > 0 && space.below > 0, "\(text.fontSize) on a display \(height) points high")
            text.string = "HTH"
            try expectInTheMiddle(plate, within: 0.75, "\(text.fontSize) on a display \(height) points high")
        }
        #expect(sizes.count >= 5, "These displays need too few font sizes: \(sizes.sorted())")
    }
}
