import AppKit
import Testing
@testable import ArpinoCore
@testable import ArpinoMac

/// The status line: its words, its size and its place, in the grid, beside a window and in the preview in Settings.

@MainActor
@Test("A long status fits its room without losing a word", arguments: [["A"], ["A", "S"]], [14.0, 28.0])
func longStatusFitsItsRoom(keys: [String], fontSize: Double) throws {
    let frame = try OverlayFrame.grid(after: keys, theme: .with(["appearance.fontSize": JSONValue(fontSize)]))
        .with(\.guidance, .init(state: .incomplete, clicksAreOn: true))
    #expect(frame.spokenText.contains(frame.visibleStatusText))
    var wrapped = 0
    for size in [CGSize(width: 400, height: 400), CGSize(width: 1_600, height: 900)] {
        let tree = frame.layers(size: size)
        let status = try #require(tree.status)
        let text = try #require(status.shownText)
        #expect(text == frame.visibleStatusText)
        #expect(status.truncationMode == .none)
        let place = tree.convert(status.bounds, from: status)
        #expect(tree.bounds.contains(place))
        #expect(place.midX > tree.bounds.midX && place.midY > tree.bounds.midY)
        expectTextFits(status)

        let widthOnOneLine = (text as NSString)
            .size(withAttributes: [.font: NSFont.systemFont(ofSize: CGFloat(fontSize), weight: .semibold)]).width
        if ceil(widthOnOneLine) > status.bounds.width - 4 {
            wrapped += 1
            #expect(status.isWrapped)
            #expect(status.fontSize >= 11 && status.fontSize <= CGFloat(fontSize))
        } else {
            #expect(!status.isWrapped && status.fontSize == CGFloat(fontSize))
        }
    }
    #expect(wrapped > 0)
}

@MainActor
@Test("A short Free Mode status sits at the top right, as large as the labels, but never huge",
      arguments: [14.0, 28, 72])
func shortStatusSitsAtTheTopRight(fontSize: Double) throws {
    let frame = try OverlayFrame.grid(
        .fullGrid, freeMode: OverlayFreeMode(FreeModeHeldKeys()),
        theme: .with(["appearance.fontSize": JSONValue(fontSize)]), pointerEffects: true)
    let tree = frame.layers(size: CGSize(width: 400, height: 400)), field = tree.bounds
    let status = try #require(tree.status), card = try #require(tree.statusCard)
    #expect(status.string as? String == "FREE · Escape to close")
    #expect(!status.isWrapped && status.truncationMode == .none)
    #expect(status.fontSize == min(CGFloat(fontSize), 28))

    #expect(card.frame.maxX == field.maxX - 12 && card.frame.minY == field.minY + 8)
    // The card is only as large as its text needs, with the same margin on both sides.
    #expect(abs(card.frame.width - status.neededRoom.width - 22) < 1.5)
    #expect(abs(card.frame.height - status.neededRoom.height - 16) < 1.5)
}

@MainActor
@Test("On-screen hints off hides only instructions: what is the case stays, and so does every label")
func hintsOffHidesOnlyInstructions() throws {
    let hidden = try VisualTheme.with(["appearance.hints": false])
    func status(_ frame: OverlayFrame) throws -> String {
        let status = try #require(frame.layers().status)
        return try #require(status.shownText)
    }

    // The grid: what to type goes away, what letting go of the key does stays.
    let shownGrid = OverlayFrame.grid(theme: .defaults, pointerEffects: true)
    let hiddenGrid = OverlayFrame.grid(theme: hidden, pointerEffects: true)
    let shownTarget = OverlayFrame.grid(after: ["A", "S", "D"], theme: .defaults, pointerEffects: true)
    let hiddenTarget = OverlayFrame.grid(after: ["A", "S", "D"], theme: hidden, pointerEffects: true)
        .with(\.releaseActs, true)
    #expect(try status(shownGrid) == "Type a row key")
    #expect(hiddenGrid.layers().status == nil)
    #expect(try status(hiddenTarget) == "Release to click")
    #expect(shownGrid.layers().labelCount == 256 && hiddenGrid.layers().labelCount == 256)
    let choosing = shownTarget.with(
        \.guidance, .init(state: .proposed, clicksAreOn: true, choiceNumber: 1, choiceCount: 3))
    #expect(try status(choosing) == "1 of 3 · Tab for next")
    // VoiceOver reads everything in both cases.
    #expect(hiddenGrid.spokenText == shownGrid.spokenText)
    #expect(hiddenTarget.spokenText.contains("Escape to close"))
    #expect(choosing.spokenText.contains("Tab or Shift-Tab to choose"))

    // On a display of ordinary size the status covers no label.
    let roomy = shownGrid.layers(size: CGSize(width: 1_440, height: 900))
    let line = try #require(roomy.status)
    let place = line.convert(line.bounds, to: roomy)
    let labels = try #require(roomy.layer(named: OverlayLayerName.labels)?.sublayers)
    #expect(labels.allSatisfy { !place.intersects($0.convert($0.bounds, to: roomy)) })

    // A window: that clicks are off is no hint.
    let shownWindow = try OverlayFrame.inWindow(stage: .rowSelected, theme: .defaults)
    let hiddenWindow = try OverlayFrame.inWindow(stage: .rowSelected, theme: hidden)
    #expect(try status(shownWindow) == "Clicks off")
    #expect(try status(hiddenWindow) == "Clicks off")
    #expect(hiddenWindow.spokenText == shownWindow.spokenText)

    // Free Mode: the same.
    let free = OverlayFrame.grid(.fullGrid, freeMode: OverlayFreeMode(FreeModeHeldKeys()), theme: hidden)
    #expect(try status(free) == "FREE · Clicks off")
}

@MainActor
@Test("On-screen hints off keeps the labels and the chosen action of Quick Mode")
func hintsOffKeepsTheLabelsOfQuickMode() throws {
    let quickMode = OverlayQuickModeAnnotation(
        statusFragments: [
            .state("Quick Mode"), .instruction("Type a label"), .state("Some controls have no label"),
            .state("Click", instructionPrefix: "Return: "), .instruction("Escape to close"),
        ],
        hints: [.init(text: "A", position: .init(x: 0.25, y: 0.4), selected: false),
                .init(text: "S", position: .init(x: 0.5, y: 0.4), selected: true)])
    let hidden = try VisualTheme.with(["appearance.hints": false])
    let frames = try [VisualTheme.defaults, hidden].map {
        try OverlayFrame.inWindow(stage: .rowSelected, theme: $0).with(\.quickMode, quickMode)
    }
    let trees = frames.map { $0.layers() }
    #expect(trees[0].status?.string as? String
        == "Quick Mode · Type a label · Some controls have no label · Return: Click · Escape to close")
    #expect(trees[1].status?.string as? String == "Quick Mode · Some controls have no label · Click")
    #expect(frames[0].spokenText == frames[1].spokenText)
    for tree in trees { #expect(try #require(tree.statusCard).frame.maxY == tree.bounds.maxY - 8) }
    for (index, text) in ["A", "S"].enumerated() {
        let labels = try trees.map { try #require($0.layer(named: OverlayLayerName.quickHint + ".\(index)")) }
        #expect(labels[0].frame == labels[1].frame)
        #expect((labels[1].sublayers?.first as? CATextLayer)?.string as? String == text)
    }
}

// MARK: The preview in Settings

/// The sample with the longest status in the app.
private func previewFrame(_ values: [SettingsPlace: JSONValue] = [:]) throws -> OverlayFrame {
    let theme = try VisualTheme.with(values, macOS: SystemAppearance(reduceMotion: true))
    return OverlayFrame.sample(theme: theme, settings: .defaults).with(\.dragStatus, [.state(longestStatus)])
}

private let longestStatus = "Holding the item · Release U to drop it at the mark · Choose the destination,"
    + " or M for Free Mode · Escape releases it here"

@MainActor
private func previewStatus(of frame: OverlayFrame, size: CGSize, scale: CGFloat) throws -> CATextLayer {
    try #require(frame.layers(size: size, scale: scale).status)
}

/// The largest size, in half points and not below 11, at which a status needs at most two lines.
private func largestFittingFontSize(for text: String, startingAt start: CGFloat, width: CGFloat) -> CGFloat {
    stride(from: start, through: 11, by: -0.5).first { size in
        let room = CATextLayer.room(for: text, fontSize: size, width: width)
        let lineHeight = NSFont.systemFont(ofSize: size, weight: .semibold).boundingRectForFont.height
        return ceil(room.width) <= width && ceil(room.height) <= ceil(lineHeight) * 2
    } ?? 11
}

@MainActor
@Test("The longest status fits the preview in Settings and covers no mark in it", arguments: [
    CGSize(width: 498, height: 458), CGSize(width: 578, height: 550),
])
func longestStatusFitsThePreview(size: CGSize) throws {
    let frame = try previewFrame()
    #expect(frame.visibleStatusText == longestStatus)
    let tree = frame.layers(size: size), field = tree.bounds
    let status = try #require(tree.status)
    #expect(status.shownText == longestStatus)
    #expect(status.isWrapped)
    #expect(status.truncationMode == .none)
    #expect(status.fontSize >= 11 && status.fontSize <= CGFloat(frame.theme.fontSize))
    expectTextFits(status)

    let reticle = try #require(tree.layer(named: OverlayLayerName.reticle))
    let card = try #require(tree.statusCard)
    #expect(field.contains(card.frame))
    #expect(status.frame.minY >= 0 && status.frame.minY + status.neededRoom.height <= card.bounds.height)
    #expect(card.frame.midY > field.midY)
    let labels = try #require(tree.layer(named: OverlayLayerName.labels)?.sublayers)
    #expect(labels.allSatisfy { !card.frame.intersects($0.frame) })
    let lines = try #require(tree.layer(named: OverlayLayerName.gridLines) as? CAShapeLayer)
    expectRect(try #require(lines.path).boundingBoxOfPath, equals: field)
    #expect(reticle.frame.size == CGSize(width: 16, height: 16))
    let target = try #require(frame.reticle)
    // The mark lies on whole pixels, so it can be half a pixel away.
    #expect(abs(reticle.frame.midX - field.minX - field.width * target.x) <= 0.25)
    #expect(abs(reticle.frame.midY - field.minY - field.height * target.y) <= 0.25)
}

@MainActor
@Test("With the smallest and the largest text, the status has the largest size that fits in two lines",
      arguments: [1, 28] as [CGFloat])
func statusTakesTheLargestSizeThatFits(fontSize: CGFloat) throws {
    let frame = try previewFrame(["appearance.fontSize": JSONValue(Double(fontSize))])
    var sizes: [CGFloat] = []
    for contentsScale: CGFloat in [1, 2] {
        let status = try previewStatus(of: frame, size: CGSize(width: 498, height: 458), scale: contentsScale)
        #expect(status.shownText == longestStatus)
        #expect(status.fontSize == largestFittingFontSize(
            for: try #require(status.string as? String), startingAt: fontSize, width: status.bounds.width - 4))
        #expect(ceil(status.neededRoom.width) <= status.bounds.width - 4)
        let lineHeight = NSFont.systemFont(ofSize: status.fontSize, weight: .semibold).boundingRectForFont.height
        #expect(ceil(status.neededRoom.height) <= ceil(lineHeight) * 2)
        sizes.append(status.fontSize)
    }
    #expect(sizes[0] == sizes[1])

    // The overlay fits long texts too, in its own larger room.
    let status = try #require(frame.layers(size: CGSize(width: 1_440, height: 900)).status)
    #expect(status.shownText == longestStatus)
    #expect(status.fontSize >= 11 && status.fontSize <= max(11, fontSize))
    expectTextFits(status)
}

@MainActor
@Test("A narrow preview has a smaller status, and the overlay has it in the configured size")
func statusIsSmallerOnlyInANarrowPreview() throws {
    let frame = try previewFrame()
    var sizes: [CGFloat] = []
    for contentsScale: CGFloat in [1, 2] {
        let status = try previewStatus(of: frame, size: CGSize(width: 470, height: 458), scale: contentsScale)
        #expect(status.fontSize == largestFittingFontSize(
            for: try #require(status.string as? String), startingAt: CGFloat(frame.theme.fontSize),
            width: status.bounds.width - 4))
        #expect(ceil(status.neededRoom.width) <= status.bounds.width - 4)
        sizes.append(status.fontSize)
    }
    #expect(sizes[0] == sizes[1])

    let status = try #require(frame.layers(size: CGSize(width: 1_440, height: 900)).status)
    #expect(abs(status.fontSize - CGFloat(frame.theme.fontSize)) < 0.001)
    expectTextFits(status)
}

// MARK: Beside a window

@MainActor
@Test("The status beside a window has all its words in every font size, and moves no label",
      arguments: [true, false], [14.0, 28.0])
func statusBesideAWindowMovesNoLabel(showingHints: Bool, fontSize: Double) throws {
    let size = CGSize(width: 1_920, height: 1_080)
    let window = NormalizedGridRect(x: 680.0 / 1_920, y: 210.0 / 1_080, width: 560.0 / 1_920, height: 332.0 / 1_080)
    let keys = ["A", "S", "D", "F", "G"]
    let cells = (0..<5).flatMap { row in
        (0..<5).map { column in GridCell(label: keys[row] + keys[column], column: column, row: row) }
    }
    let theme = try VisualTheme.with([
        "appearance.fontSize": JSONValue(fontSize), "appearance.hints": .boolean(showingHints),
    ])
    let base = try OverlayFrame.inWindow(window, cells: cells, cellsPerSide: 5, theme: theme)
    #expect(base.visibleStatusText == "Clicks off")
    let frames = [base] + [OverlayGuidanceState.incomplete, .changed, .proposed, .awaitingRelease].map {
        base.with(\.guidance, .init(state: $0, clicksAreOn: false))
    }
    var places: [[CGRect]] = []
    for frame in frames {
        let root = frame.layers(size: size)
        let card = try #require(root.statusCard)
        #expect(card.superlayer === root)
        let status = try #require(card.status)
        #expect(status.shownText == frame.visibleStatusText)
        #expect(status.truncationMode == .none)
        #expect(status.fontSize >= 11 && status.fontSize <= CGFloat(fontSize))
        expectTextFits(status)
        #expect(root.bounds.contains(card.frame))
        #expect(!(try #require(root.layer(named: OverlayLayerName.window)).frame.intersects(card.frame)))
        places.append(try #require(root.layer(named: OverlayLayerName.labels)?.sublayers).map(\.frame))
    }
    #expect(places[0].count == 25 && places.allSatisfy { $0 == places[0] })
}

/// A look may have labels without a backing. The card then has the color of the backdrop, and still hides the screen.
@MainActor
@Test("The status beside a window lies on an opaque card, in every theme")
func statusBesideAWindowLiesOnAnOpaqueCard() throws {
    let transparentLabels: [SettingsPlace: JSONValue] = [
        "appearance.colors.labelPlate": "#00000000", "appearance.highContrast.colors.labelPlate": "#00000000",
    ]
    for values in [[:], transparentLabels] {
        for appearance in [SystemAppearance(), SystemAppearance(highContrast: true)] {
            let theme = try VisualTheme.with(values, macOS: appearance)
            let window = NormalizedGridRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            let frame = try OverlayFrame.inWindow(window, theme: theme)
            let root = frame.layers(size: CGSize(width: 1_920, height: 1_080))
            let card = try #require(root.statusCard), status = try #require(card.status)
            #expect(card.superlayer === root)
            #expect(card.backgroundColor == theme.plate(.labelPlate).cgColor)
            #expect(status.foregroundColor == theme.color(.labels).cgColor)
            #expect(card.opacity == 1 && card.sublayers == [status])
            #expect(status.string as? String == frame.visibleStatusText)
        }
    }
}
