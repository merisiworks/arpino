import AppKit
@testable import ArpinoCore
import Testing
@testable import ArpinoMac

// MARK: What the tests draw

extension RuntimeEnvironment {
    /// One display of 1440 by 900 points, in this look.
    static func oneDisplay(theme: VisualTheme = .defaults, pointerEffects: Bool = false) -> RuntimeEnvironment {
        RuntimeEnvironment.ready.with(\.theme, theme).with(\.capability.clicksAreOn, pointerEffects)
    }
}

extension GridEngine {
    /// A grid whose last key was held long enough to nudge the target.
    static func nudging(after events: [GridEvent] = []) -> GridEngine {
        var engine = GridEngine()
        for event in events + ["A", "S", "D"].map(GridEvent.selectionKey) { _ = engine.handle(event) }
        _ = engine.beginNudge()
        return engine
    }

    /// The state after one nudge of one point to the right.
    mutating func nudgeRight() -> GridSnapshot {
        nudge(.right, by: 1, in: OverlayGeometry(display: DisplaySnapshot.oneDisplay.displays[0])).snapshot
    }
}

extension OverlayFrame {
    /// The grid of one display after these keys.
    static func grid(
        after keys: [String] = [], generation: UInt64 = 1, theme: VisualTheme = .defaults, pointerEffects: Bool = false
    ) -> OverlayFrame {
        var engine = GridEngine()
        for key in keys { _ = engine.handle(.selectionKey(key)) }
        return grid(engine.snapshot, generation: generation, theme: theme, pointerEffects: pointerEffects)
    }

    /// The grid of one display in this state, or Free Mode.
    static func grid(
        _ interaction: GridSnapshot, freeMode: OverlayFreeMode? = nil, generation: UInt64 = 1,
        theme: VisualTheme = .defaults, pointerEffects: Bool = false
    ) -> OverlayFrame {
        let environment = RuntimeEnvironment.oneDisplay(theme: theme, pointerEffects: pointerEffects)
        return OverlayFrame(
            presentationGeneration: generation, environment: environment,
            geometry: OverlayGeometry(display: environment.displaySnapshot.displays[0]), grid: interaction,
            freeMode: freeMode)
    }

    /// The layers that the overlay shows for this frame.
    @MainActor
    func layers(size: CGSize = CGSize(width: 1_024, height: 640), scale: CGFloat = 2) -> CALayer {
        OverlayDrawing(of: self, size: size, scale: scale).root
    }
}

// MARK: What the tests read

extension CALayer {
    /// The first layer with this name in this tree.
    func layer(named name: String) -> CALayer? { allLayers.first { $0.name == name } }

    /// This layer and all layers below it.
    var allLayers: [CALayer] { [self] + (sublayers ?? []).flatMap(\.allLayers) }

    /// True if this layer or one below it moves or fades.
    var isAnimated: Bool { allLayers.contains { $0.animationKeys()?.isEmpty == false } }

    /// The number of labels in the grid.
    var labelCount: Int? { layer(named: OverlayLayerName.labels)?.sublayers?.count }

    /// The status, if this tree shows one.
    var status: CATextLayer? { layer(named: OverlayLayerName.status) as? CATextLayer }

    /// What the status lies on.
    var statusCard: CALayer? { layer(named: OverlayLayerName.statusCard) }

    /// A picture of this tree with one pixel for each point.
    func picture(size: CGSize) throws -> NSBitmapImageRep {
        let picture = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0))
        render(in: try #require(NSGraphicsContext(bitmapImageRep: picture)).cgContext)
        return picture
    }
}

extension CATextLayer {
    /// The text as the frame writes it. On screen, spaces that do not break hold each part together.
    var shownText: String? { (string as? String)?.replacingOccurrences(of: "\u{A0}", with: " ") }

    /// The room that a status needs for its text, at the size of its font and in its own width.
    var neededRoom: CGRect {
        Self.room(for: string as? String ?? "", fontSize: fontSize, width: bounds.width - 4)
    }

    /// The room that a status needs for this text.
    static func room(for text: String, fontSize: CGFloat, width: CGFloat) -> CGRect {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        paragraph.lineBreakMode = .byWordWrapping
        return (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .paragraphStyle: paragraph,
            ])
    }
}

/// The status has room for its whole text.
func expectTextFits(_ status: CATextLayer, sourceLocation: SourceLocation = #_sourceLocation) {
    let room = status.neededRoom
    #expect(ceil(room.width) <= status.bounds.width - 4, sourceLocation: sourceLocation)
    #expect(ceil(room.height) + 4 <= status.bounds.height, sourceLocation: sourceLocation)
}

/// The badge has this text and is wide enough for it. Nil means no badge.
@MainActor
func expectBadge(_ text: String?, in root: CALayer, sourceLocation: SourceLocation = #_sourceLocation) throws {
    let badge = root.layer(named: OverlayLayerName.badge)
    guard let text else {
        #expect(badge == nil, sourceLocation: sourceLocation)
        return
    }
    let label = try #require(badge?.sublayers?.first as? CATextLayer, sourceLocation: sourceLocation)
    #expect(label.string as? String == text, sourceLocation: sourceLocation)
    let width = (text as NSString)
        .size(withAttributes: [.font: NSFont.systemFont(ofSize: label.fontSize, weight: .bold)]).width
    #expect(label.frame.width >= width, sourceLocation: sourceLocation)
}

func expectRect(_ actual: CGRect, equals expected: CGRect, sourceLocation: SourceLocation = #_sourceLocation) {
    let isEqual = abs(actual.minX - expected.minX) < 0.000_001 && abs(actual.minY - expected.minY) < 0.000_001
        && abs(actual.width - expected.width) < 0.000_001 && abs(actual.height - expected.height) < 0.000_001
    #expect(isEqual, "\(actual) is not \(expected)", sourceLocation: sourceLocation)
}

/// The color is the one that a settings file writes as `hex`, which is `#RRGGBB` or `#RRGGBBAA`.
func expectColor(
    _ actual: CGColor?, equals hex: String, alpha: CGFloat? = nil, sourceLocation: SourceLocation = #_sourceLocation
) throws {
    let digits = hex.count == 7 ? hex.dropFirst() + "FF" : hex.dropFirst()
    let value = try #require(UInt64(digits, radix: 16), sourceLocation: sourceLocation)
    let expected = [24, 16, 8, 0].map { CGFloat((value >> $0) & 0xFF) / 255 }
    let color = try #require(
        actual.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB), sourceLocation: sourceLocation)
    let isEqual = abs(color.redComponent - expected[0]) < 0.001 && abs(color.greenComponent - expected[1]) < 0.001
        && abs(color.blueComponent - expected[2]) < 0.001 && abs(color.alphaComponent - (alpha ?? expected[3])) < 0.001
    #expect(isEqual, "\(color) is not \(hex)", sourceLocation: sourceLocation)
}
