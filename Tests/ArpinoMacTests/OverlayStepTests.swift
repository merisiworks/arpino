import AppKit
@testable import ArpinoCore
import QuartzCore
import Testing

@testable import ArpinoMac

/// What each step leaves of the grid. A key takes away what it rules out, so that the screen below becomes visible
/// again.
@Suite("The grid after each key")
@MainActor
struct OverlayStepTests {
    // MARK: What stays

    @Test("Each key leaves less of the grid: the chosen row, then the chosen cell, and at last only the target")
    func eachKey() throws {
        let overlay = try TypingOverlay(reduceMotion: true)
        try overlay.draw()
        let size = CGSize(width: 1_024, height: 640)
        func expectVisible(_ place: CGRect?) {
            #expect(overlay.grid?.frame == place && overlay.drawing.visibleGrid == place)
            #expect((overlay.backdrop != nil) == (place != nil))
            // The material counts from the bottom.
            #expect(overlay.view.material.isHidden == (place == nil))
            if let place {
                #expect(overlay.view.material.frame == CGRect(
                    x: place.minX, y: size.height - place.maxY, width: place.width, height: place.height))
            }
        }
        expectVisible(CGRect(origin: .zero, size: size))
        try overlay.send(.selectionKey("S"))
        expectVisible(CGRect(x: 0, y: 40, width: 1_024, height: 40))
        try overlay.send(.selectionKey("D"))
        expectVisible(CGRect(x: 128, y: 40, width: 64, height: 40))
        try overlay.send(.selectionKey("A"))
        expectVisible(nil)
        #expect(overlay.drawing.root.layer(named: OverlayLayerName.reticle) != nil)
        #expect(overlay.drawing.root.status != nil)
    }

    @Test("Backspace brings back at once what the last key has hidden")
    func backspace() throws {
        let overlay = try TypingOverlay(typing: ["A", "A"])
        #expect(try overlay.send(.undo).content == .grid(.rowSelected))
        #expect(overlay.grid?.frame == CGRect(x: 0, y: 0, width: 1_024, height: 40) && overlay.fading == nil)
        try overlay.send(.undo)
        #expect(overlay.grid?.frame == CGRect(x: 0, y: 0, width: 1_024, height: 640) && overlay.fading == nil)
    }

    @Test("Only the whole grid and its material have round corners")
    func roundCorners() throws {
        let overlay = try TypingOverlay(typing: [])
        #expect(overlay.backdrop?.cornerRadius == 12)
        let mask = try #require(overlay.view.material.maskImage)
        // The middle of the picture stretches, and its corners keep their size.
        #expect(mask.size == CGSize(width: 25, height: 25) && mask.resizingMode == .stretch)
        #expect(mask.capInsets.top == 12 && mask.capInsets.left == 12)
        let picture = NSBitmapImageRep(
            cgImage: try #require(mask.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        let last = picture.pixelsWide - 1
        for (x, y, isVisible) in [
            (0, 0, false), (last, 0, false), (0, last, false), (last, last, false), (last / 2, last / 2, true),
        ] {
            #expect(try #require(picture.colorAt(x: x, y: y)).alphaComponent == (isVisible ? 1 : 0), "\(x), \(y)")
        }
        try overlay.send(.selectionKey("A"))
        #expect(overlay.view.material.maskImage == nil)
    }

    @Test("Free Mode has no grid, no backdrop and no material. The grid after it is complete")
    func freeMode() throws {
        let overlay = try TypingOverlay(reduceMotion: true)
        let frame = OverlayFrame.grid(
            .fullGrid, freeMode: OverlayFreeMode(FreeModeHeldKeys(), origin: NormalizedGridPoint(x: 0.25, y: 0.75)))
        overlay.view.show(frame)
        #expect(overlay.grid == nil && overlay.backdrop == nil && overlay.view.material.isHidden)
        #expect(overlay.drawing.root.layer(named: OverlayLayerName.freeModeMark) != nil)
        try overlay.draw()
        #expect(overlay.grid?.frame == overlay.drawing.field && !overlay.view.material.isHidden)
    }

    @Test("While a target is nudged, only its mark, the crosshair, the badge and the status are visible")
    func nudge() {
        let frame = OverlayFrame.grid(GridEngine.nudging().snapshot)
        #expect(frame.content == .nudge)
        let root = frame.layers()
        #expect(root.layer(named: OverlayLayerName.grid) == nil)
        for name in [OverlayLayerName.nudgeCrosshair, OverlayLayerName.reticle, OverlayLayerName.status] {
            #expect(root.layer(named: name) != nil, "\(name)")
        }
    }

    @Test("Quick Mode has no grid and no material")
    func quickMode() throws {
        let overlay = try TypingOverlay(typing: ["A"])
        let hints = [OverlayQuickHint(text: "A", position: .init(x: 0.25, y: 0.4), selected: false)]
        let frame = OverlayFrame.grid(after: ["A"]).with(
            \.quickMode, .init(statusFragments: [.state("Quick Mode")], hints: hints))
        overlay.view.show(frame)
        #expect(overlay.grid == nil && overlay.fading == nil && overlay.view.material.isHidden)
    }

    @Test("The preview in Settings shows the whole grid, although it has a target")
    func preview() throws {
        let sample = OverlayFrame.sample(theme: .defaults, settings: .defaults)
        let drawing = OverlayDrawing(of: sample, size: CGSize(width: 480, height: 300), scale: 2)
        #expect(drawing.visibleGrid == drawing.field)
        #expect(drawing.root.layer(named: OverlayLayerName.reticle) != nil)
    }

    @Test("A suggestion dims only the small grid, which fades from that strength after the third key")
    func faintGrid() throws {
        let overlay = try TypingOverlay(typing: ["A", "S"])
        let normal = overlay.view.gridPane.opacity
        let cell = try #require(overlay.drawing.frame.subgridRegion)
        overlay.engine.take()
        overlay.change = {
            $0.with(\.showsFaintSubgrid, true).with(\.guidance, .init(
                state: .proposed, proposedPoint: cell.center, proposedControl: cell, clicksAreOn: true))
        }
        try overlay.draw()
        #expect(overlay.view.gridPane.opacity == normal * 0.35)
        #expect(overlay.grid?.layer(named: OverlayLayerName.subgrid) != nil)
        #expect(overlay.drawing.root.layer(named: OverlayLayerName.guidanceHalo)?.opacity == 1)
        overlay.change = { $0 }
        _ = overlay.engine.handle(.undo)
        try overlay.send(.selectionKey("D"))
        let fade = try #require(overlay.fading?.animation(forKey: "arpino.overlay.fadeOut") as? CABasicAnimation)
        #expect(fade.fromValue as? Float == 0.35)
        #expect(overlay.view.gridPane.opacity == normal)
    }

    // MARK: What fades out

    @Test("The rest of the grid fades out in 140 milliseconds below the new drawing, without the marks and the status")
    func rest() throws {
        let overlay = try TypingOverlay(typing: ["A"])
        let fading = try #require(overlay.fading)
        #expect(overlay.view.grids.first === fading && fading.opacity == 0)
        let fade = try #require(fading.animation(forKey: "arpino.overlay.fadeOut") as? CABasicAnimation)
        #expect(fade.keyPath == "opacity" && fade.fromValue as? Int == 1 && fade.duration == 0.14)
        // A later step has a chosen region and a mark too.
        try overlay.send(.selectionKey("S"))
        try overlay.send(.selectionKey("D"))
        let cell = try #require(overlay.fading)
        #expect(cell.layer(named: OverlayLayerName.subgrid) != nil)
        for layer in fading.allLayers + cell.allLayers {
            #expect(![
                OverlayLayerName.statusCard, OverlayLayerName.badge, OverlayLayerName.reticle,
                OverlayLayerName.selectedRegion,
            ].contains(layer.name))
        }
    }

    @Test("The chosen row never gets darker, because nothing fades out below it")
    func chosenRow() throws {
        let overlay = try TypingOverlay(typing: ["S"])
        let visible = try #require((overlay.fading?.mask as? CAShapeLayer)?.path)
        for (y, isVisible) in [(20, true), (60, false), (100, true)] as [(CGFloat, Bool)] {
            #expect(visible.contains(CGPoint(x: 500, y: y), using: .evenOdd) == isVisible)
        }
    }

    @Test("Each key starts a fade of its own, and ends the one before it")
    func eachKeyFades() throws {
        let overlay = try TypingOverlay(typing: [])
        var earlier: CALayer?
        for _ in 1...3 {
            try overlay.send(.selectionKey("A"))
            let fading = try #require(overlay.fading)
            #expect(fading !== earlier && earlier?.superlayer == nil)
            #expect(overlay.view.grids.count == (overlay.grid == nil ? 1 : 2))
            earlier = fading
        }
        overlay.view.clear()
        #expect(earlier?.superlayer == nil)
    }

    @Test("Without animations, and with Reduce Motion, nothing fades", arguments: [(false, false), (true, true)])
    func withoutMotion(uiAnimations: Bool, reduceMotion: Bool) throws {
        let overlay = try TypingOverlay(uiAnimations: uiAnimations, reduceMotion: reduceMotion)
        try overlay.draw()
        try overlay.send(.selectionKey("A"))
        #expect(overlay.fading == nil)
    }

    @Test("In a window that is not in the middle of the display, the grid fades out where it was",
          arguments: ["S", "T"])
    func inAWindow(row: String) throws {
        let overlay = try TypingOverlay(
            typing: [], window: NormalizedGridRect(x: 0.1, y: 0.05, width: 0.6, height: 0.7))
        let place = try #require(overlay.grid?.frame)
        try overlay.send(.selectionKey(row))
        #expect(overlay.fading?.frame == place && overlay.fading?.superlayer?.frame == overlay.drawing.root.frame)
    }

    @Test("When Continuous Grid starts again with the whole grid, the fade ends")
    func continuousGrid() throws {
        let overlay = try TypingOverlay(typing: ["A"])
        #expect(overlay.fading != nil)
        _ = overlay.engine.handle(.undo)
        #expect(try overlay.send(.toggleContinuousGrid).isContinuous)
        #expect(overlay.fading == nil && overlay.grid?.frame == overlay.drawing.field)
    }

    @Test("A new drawing of the same step goes on with the fade")
    func newDrawing() throws {
        let overlay = try TypingOverlay(typing: ["A"])
        let fading = try #require(overlay.fading), drawing = overlay.drawing.root
        try overlay.draw()
        #expect(overlay.fading === fading && fading.animation(forKey: "arpino.overlay.fadeOut") != nil)
        #expect(drawing.superlayer == nil && overlay.view.canvas.sublayers == [overlay.drawing.root])
        #expect(overlay.view.grids.count == 2)
    }

    // MARK: What lights up

    @Test("The chosen region appears within 80 milliseconds, and its glow is strongest for a moment")
    func chosenRegion() throws {
        let overlay = try TypingOverlay(typing: ["A"])
        let region = try #require(overlay.drawing.selectedRegion)
        let appearance = try #require(region.animation(forKey: "arpino.overlay.selection") as? CABasicAnimation)
        #expect(appearance.keyPath == "opacity" && appearance.duration == 0.08 && region.opacity == 1)
        let glow = try #require(region.animation(forKey: "arpino.overlay.selectionGlow") as? CAKeyframeAnimation)
        let strengths = try #require(glow.values as? [NSNumber]).map(\.floatValue)
        #expect(glow.keyPath == "shadowOpacity" && glow.duration == 0.2)
        #expect(strengths[1] > strengths[0] && strengths[2] == region.shadowOpacity)
        #expect(region.animationKeys()?.count == 2 && region.shadowPath != nil)

        #expect(appearance.beginTime == overlay.drawing.start && glow.beginTime == overlay.drawing.start)

        // With Reduce Motion it has the same place and border, and no glow.
        let still = try TypingOverlay(typing: ["A"], reduceMotion: true)
        let quiet = try #require(still.drawing.selectedRegion)
        #expect(!still.drawing.root.isAnimated && quiet.shadowOpacity == 0)
        #expect(quiet.frame == region.frame && quiet.borderWidth == region.borderWidth && quiet.borderWidth > 0)
    }

    @Test("A chosen region lights up once. A step of an arrow key, and Delete after it, move only the mark")
    func stepsOfAnArrowKey() throws {
        let overlay = try TypingOverlay(typing: [])
        var last = overlay.drawing.start
        for key in ["A", "S"] {
            try overlay.send(.selectionKey(key))
            let start = overlay.drawing.start, mark = overlay.drawing.frame.reticle
            #expect(start > last)
            try overlay.nudge(.right, by: 1)
            #expect(overlay.drawing.start == start && overlay.drawing.frame.reticle != mark)
            try overlay.send(.undo)
            #expect(overlay.drawing.start == start && overlay.drawing.frame.reticle == mark)
            last = start
        }
        // Now Delete goes back to the row.
        try overlay.send(.undo)
        #expect(overlay.drawing.start > last)
    }

    /// Somebody can type faster than the overlay draws.
    @Test("Everything else that is chosen lights up, also if the overlay has shown nothing in between")
    func otherChoices() throws {
        let overlay = try TypingOverlay(typing: ["A"])
        var last = overlay.drawing.start
        func expectLight(_ sourceLocation: SourceLocation = #_sourceLocation, _ change: () -> Void) throws {
            change()
            try overlay.draw()
            #expect(overlay.drawing.start > last, sourceLocation: sourceLocation)
            last = overlay.drawing.start
        }
        // Another row, a square, and the same square when a click key takes it
        try expectLight { for event in [.undo, .selectionKey("S")] as [GridEvent] { _ = overlay.engine.handle(event) } }
        try expectLight { _ = overlay.engine.handle(.selectionKey("D")) }
        try expectLight { overlay.engine.take() }
        // The same square on another display
        let display = DisplayDescriptor(id: 2, frame: DesktopRect(x: 1_024, y: 0, width: 1_024, height: 640))
        try expectLight { overlay.change = { $0.with(\.geometry, OverlayGeometry(display: display)) } }
    }
}
