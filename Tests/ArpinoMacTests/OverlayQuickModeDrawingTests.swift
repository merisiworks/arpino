import AppKit
@testable import ArpinoCore
import Testing
@testable import ArpinoMac

/// How the overlay draws Quick Mode: a label for each control, and the status where it covers none of them.

@MainActor
@Test("Quick Mode draws labels that are easy to read, and no grid", arguments: [false, true])
func quickModeDrawsLabelsAndNoGrid(highContrast: Bool) throws {
    let theme = VisualTheme(.defaults, macOS: SystemAppearance(highContrast: highContrast, reduceMotion: true))
    let frame = try OverlayFrame.inWindow(theme: theme).with(\.quickMode, .init(
        statusFragments: [.state("Quick Mode"), .clicksOff],
        hints: [.init(text: "A", position: .init(x: 0.25, y: 0.4), selected: false),
                .init(text: "S", position: .init(x: 0.5, y: 0.4), selected: true)]))
    let size = CGSize(width: 800, height: 600)
    let tree = frame.layers(size: size)
    // These are labels of areas, so they have no control with an outline or a line to it.
    for name in [OverlayLayerName.grid, OverlayLayerName.quickControl, OverlayLayerName.quickLine] {
        #expect(tree.layer(named: name) == nil, "\(name)")
    }

    let card = try expectStatusCardAtTheBottomRight(of: tree)
    #expect(card.frame.midY > size.height / 2)
    #expect(tree.status != nil)
    let label = try #require(tree.layer(named: OverlayLayerName.quickHint + ".0"))
    let selected = try #require(tree.layer(named: OverlayLayerName.quickHint + ".1"))
    #expect(label.bounds.size == CGSize(width: 24, height: 24))
    #expect(selected.bounds.size == label.bounds.size)
    #expect((label.sublayers?.first as? CATextLayer)?.fontSize == 15)
    #expect(label.borderWidth == 1 && selected.borderWidth == 2)
    #expect((label.borderColor?.alpha ?? 0) >= 0.5)
    #expect(label.backgroundColor != selected.backgroundColor)
    for label in [label, selected] {
        #expect(label.backgroundColor?.alpha == 1)
        #expect(try contrast(of: label) >= (highContrast ? 7 : 4.5))
        #expect(!card.frame.intersects(label.frame))
    }
}

@MainActor
@Test("The keys of a label fit into it, also the widest letters",
      arguments: ["W", "WW", "M;", "ЖЖ"], [OverlayQuickHint.Size.regular, .small])
func keysFitIntoTheirLabel(keys: String, size: OverlayQuickHint.Size) throws {
    let hint = OverlayQuickHint(text: keys, position: .init(x: 0.5, y: 0.5), selected: false, size: size)
    let tree = try OverlayFrame.inWindow(theme: .defaults)
        .with(\.quickMode, .init(statusFragments: [], hints: [hint])).layers()
    let label = try #require(tree.layer(named: OverlayLayerName.quickHint + ".0"))
    let text = try #require(label.sublayers?.first as? CATextLayer)
    let font = NSFont.systemFont(ofSize: text.fontSize, weight: .bold)
    let width = (keys as NSString).size(withAttributes: [.font: font]).width
    // One point on each side is the border.
    #expect(width <= label.bounds.width - 2 && text.fontSize > (size == .regular ? 13 : 9.5))
    #expect(label.bounds.size == CGSize(width: size.width(of: keys), height: size.height))
}

@MainActor
@Test("For the choice of an area, lines divide the window into four times four areas, below the letters")
func areasHaveLines() throws {
    let letters = (0..<16).map { index in
        OverlayQuickHint(
            text: "A", position: .init(x: (Double(index % 4) + 0.5) / 4, y: (Double(index / 4) + 0.5) / 4),
            selected: false)
    }
    func window(showsAreas: Bool) throws -> CALayer {
        let tree = try OverlayFrame.inWindow(theme: .defaults)
            .with(\.quickMode, .init(statusFragments: [], hints: letters, showsAreas: showsAreas)).layers()
        return try #require(tree.layer(named: OverlayLayerName.window))
    }
    #expect(try window(showsAreas: false).layer(named: OverlayLayerName.quickAreas) == nil)

    let window = try window(showsAreas: true), field = window.bounds
    let lines = try #require(window.sublayers?.first as? CAShapeLayer)
    #expect(lines.name == OverlayLayerName.quickAreas)
    let path = try #require(lines.path).copy(strokingWithWidth: 1, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
    for step in 0..<8 {
        let share = CGFloat(step) / 8, isLine = [2, 4, 6].contains(step)
        #expect(path.contains(CGPoint(x: field.minX + field.width * share, y: field.minY + 5)) == isLine)
        #expect(path.contains(CGPoint(x: field.minX + 5, y: field.minY + field.height * share)) == isLine)
    }
}

@MainActor
@Test("A long Quick Mode status wraps and stays at the bottom right")
func longQuickModeStatusWraps() throws {
    let text = "Quick Mode · Some controls have no label · Command Option Shift Control F20 to double-click"
        + " · Return to confirm · Escape to close"
    let tree = try OverlayFrame.inWindow(theme: .defaults)
        .with(\.quickMode, .init(statusFragments: [.state(text)], hints: []))
        .layers(size: CGSize(width: 360, height: 240))
    let status = try #require(tree.status)
    #expect(status.isWrapped)
    #expect(status.frame.height > 22)
    try expectStatusCardAtTheBottomRight(of: tree)
}

private let shortStatus = "Quick Mode"
private let longStatus = "Quick Mode · Typed AS · Some controls have no label · Space to click · Z to double-click"
    + " · N to right-click · X to middle-click · Return: Right triple-click · Escape to close"

@MainActor
@Test("In each corner of the window, the status stays in the room that the labels leave for it", arguments: [
    OverlayCorner.bottomRight, .bottomLeft, .topRight, .topLeft,
], [shortStatus, longStatus])
func statusStaysInItsRoom(corner: OverlayCorner, text: String) throws {
    for window in [DesktopRect(x: 100, y: 50, width: 1_000, height: 700),
                   DesktopRect(x: 100, y: 50, width: 300, height: 260)] {
        for fontSize in [8.0, 14, 28] {
            let room = OverlayStatusCard.area(for: [text], in: corner, of: window, fontSize: fontSize)
            let card = try #require(quickMode(text, at: .inside(corner), of: window, fontSize: fontSize).statusCard)
            #expect(card.superlayer?.name == OverlayLayerName.window)
            #expect(CGRect(x: room.x, y: room.y, width: room.width, height: room.height).contains(card.frame),
                    "\(window), \(fontSize) points")
            #expect(abs(corner.isLeft ? card.frame.minX - window.x - 12 : window.maxX - 12 - card.frame.maxX) < 0.001)
            #expect(abs(corner.isTop ? card.frame.minY - window.y - 8 : window.maxY - 8 - card.frame.maxY) < 0.001)
        }
    }
}

// MARK: Beside the window

@MainActor
@Test("Beside the window, the status is only as large as its text, and it stays at the corner of the window",
      arguments: [OverlayStatusCard.Place.above, .below], [14.0, 28])
func statusBesideTheWindow(place: OverlayStatusCard.Place, fontSize: Double) throws {
    let window = DesktopRect(x: 600, y: 200, width: 256, height: 260)
    var sizes: [CGSize] = []
    for text in [shortStatus, longStatus] {
        let root = try quickMode(text, at: place, of: window, fontSize: fontSize)
        let card = try #require(root.statusCard), status = try #require(card.status)
        #expect(card.superlayer === root && status.shownText == text)
        #expect(abs(card.frame.maxX - window.maxX) < 0.001)
        #expect(abs(place == .above ? card.frame.maxY - window.y + 8 : card.frame.minY - window.maxY - 8) < 0.001)
        #expect(card.bounds.size == CGSize(width: status.frame.width + 16, height: status.frame.height + 12))
        #expect(card.bounds.contains(status.frame))
        expectTextFits(status)
        sizes.append(card.bounds.size)
    }
    #expect(sizes[0].width < sizes[1].width && sizes[0].height < sizes[1].height)
}

@MainActor
@Test("The status beside a window at the edge of the display stays on the display")
func statusStaysOnTheDisplay() throws {
    for (x, left) in [(0.0, 8.0), (1_240, nil)] {
        let window = DesktopRect(x: x, y: 200, width: 200, height: 300)
        let card = try #require(quickMode(longStatus, at: .above, of: window).statusCard).frame
        #expect(left.map { card.minX == $0 } ?? (card.maxX == 1_432), "\(card)")
    }
}

@MainActor
@Test("On a display left of and above the main one, the status has the same place beside the window")
func statusOnAnotherDisplay() throws {
    let window = DesktopRect(x: 600, y: 200, width: 256, height: 260)
    let card = try #require(quickMode(longStatus, at: .above, of: window).statusCard).frame
    let other = try #require(quickMode(
        longStatus, at: .above, of: DesktopRect(x: window.x - 1_920, y: window.y - 1_080, width: 256, height: 260),
        display: DesktopRect(x: -1_920, y: -1_080, width: 1_440, height: 900)).statusCard).frame
    #expect(card == other)
}

@MainActor
@Test("Beside a narrow window, the whole status is visible and covers nothing of the window",
      arguments: [(40.0, OverlayStatusCard.Place.right), (1_300, .left)], [14.0, 28])
func statusBesideANarrowWindow(left: (x: Double, place: OverlayStatusCard.Place), fontSize: Double) throws {
    let window = DesktopRect(x: left.x, y: 0, width: 100, height: 900)
    for text in [shortStatus, longStatus] {
        let root = try quickMode(text, at: left.place, of: window, fontSize: fontSize)
        let card = try #require(root.statusCard), status = try #require(card.status)
        #expect(card.superlayer === root && root.bounds.insetBy(dx: 8, dy: 8).contains(card.frame))
        #expect(abs(left.place == .right ? card.frame.minX - 148 : 1_292 - card.frame.maxX) < 0.001)
        #expect(abs(card.frame.maxY - 892) < 0.001 && status.shownText == text)
        expectTextFits(status)
    }
}

/// Quick Mode without labels, with this status.
@MainActor
private func quickMode(
    _ text: String, at place: OverlayStatusCard.Place, of window: DesktopRect, fontSize: Double = 14,
    display: DesktopRect = DesktopRect(x: 0, y: 0, width: 1_440, height: 900)
) throws -> CALayer {
    let displays = DisplaySnapshot(generation: 1, displays: [DisplayDescriptor(id: 1, frame: display)])
    return OverlayFrame.grid(theme: try .with(["appearance.fontSize": JSONValue(fontSize)]))
        .with(\.geometry, try OverlayGeometry(window: 900, frame: window, on: displays))
        .with(\.quickMode, .init(statusFragments: [.state(text)], hints: [], statusPlace: place))
        .layers(size: CGSize(width: display.width, height: display.height))
}

@MainActor
@discardableResult
private func expectStatusCardAtTheBottomRight(
    of tree: CALayer, sourceLocation: SourceLocation = #_sourceLocation
) throws -> CALayer {
    let window = try #require(tree.layer(named: OverlayLayerName.window))
    let card = try #require(window.statusCard), field = window.bounds
    #expect(abs(card.frame.maxX - (field.maxX - 12)) < 0.001, sourceLocation: sourceLocation)
    #expect(abs(card.frame.maxY - (field.maxY - 8)) < 0.001, sourceLocation: sourceLocation)
    #expect(card.frame.minY >= field.minY, sourceLocation: sourceLocation)
    return card
}

/// The contrast between the text of a label and its background, as WCAG defines it.
private func contrast(of label: CALayer) throws -> Double {
    func luminance(_ color: CGColor?) throws -> Double {
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let color = try #require(color?.converted(to: sRGB, intent: .defaultIntent, options: nil))
        let channels = try #require(color.components).prefix(3).map { component -> Double in
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        try #require(channels.count == 3)
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }
    let text = try luminance((label.sublayers?.first as? CATextLayer)?.foregroundColor)
    let background = try luminance(label.backgroundColor)
    return (max(text, background) + 0.05) / (min(text, background) + 0.05)
}
