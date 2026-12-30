import AppKit
@testable import ArpinoCore
import Testing
@testable import ArpinoMac

@Suite("The panel of the overlay, and VoiceOver")
@MainActor
struct OverlayPanelBehaviorTests {
    /// The view of the overlay, and what VoiceOver hears of it.
    @MainActor
    private final class SpokenOverlay {
        private(set) var heard: [String] = []
        private(set) lazy var view = OverlayView(size: .oneDisplay) { [weak self] in self?.heard.append($0) }

        /// Shows a frame and expects that VoiceOver has heard these texts since the start.
        func show(_ frame: OverlayFrame, expect texts: [String], sourceLocation: SourceLocation = #_sourceLocation) {
            view.show(frame)
            #expect(heard == texts, sourceLocation: sourceLocation)
        }
    }

    /// In Mission Control, the grid can choose a window or a space.
    @Test("The panel takes no click and no key. It is above menus, on every Space and in full screen, and stays there")
    func noFocusAndNoClick() {
        let panel = OverlayPanel()
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.ignoresMouseEvents)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        #expect(panel.level > .popUpMenu)
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]))
    }

    @Test("In the panel, the screen shines through the grid and its material together, and through nothing else",
          arguments: [0.1, 0.5])
    func opacity(opacity: Double) async throws {
        let theme = try VisualTheme.with(["appearance.opacity": JSONValue(opacity), "appearance.animations": false])
        let panel = OverlayPanel(), view = OverlayView { _ in }
        panel.contentView = view
        panel.setFrame(NSRect(origin: .zero, size: .oneDisplay), display: true)
        view.show(.grid(theme: theme))
        // AppKit must not change this later.
        panel.displayIfNeeded()
        await mainQueueTurn()
        let drawing = try #require(view.drawing)
        #expect(view.gridPane.opacity == Float(opacity) && !view.material.isHidden && view.grids == [drawing.grid])
        for layer in [try #require(view.layer), view.canvas, drawing.root, drawing.window, drawing.grid] {
            #expect(layer.opacity == 1, "\(layer.name ?? "The layer of a view")")
        }
    }

    // MARK: VoiceOver

    /// VoiceOver goes into the panel when it opens. Without a text in it, VoiceOver only says that it is empty.
    @Test("In the panel, VoiceOver finds the whole status of every step", arguments: [false, true])
    func everyStep(clicks: Bool) throws {
        let host = OverlayHost(loupe: nil), panel = host.panel
        for keys in [[], ["A"], ["A", "S"], ["A", "S", "D"]] {
            let frame = OverlayFrame.grid(after: keys, pointerEffects: clicks)
            host.prepare(frame, on: try .inRow(100))
            let text = try #require(panel.contentView)
            #expect(text.accessibilityValue() as? String == frame.spokenText)
            #expect(text.isAccessibilityElement() && text.accessibilityRole() == .staticText)
            #expect(panel.isAccessibilityElement() && panel.accessibilityLabel() == "Arpino overlay")
        }
        host.hide()
        #expect(panel.contentView?.accessibilityValue() == nil)
    }

    @Test("When the overlay opens and at each step to a target, VoiceOver says nothing by itself")
    func steps() {
        let overlay = SpokenOverlay()
        for keys in [[], ["A"], ["A", "S"], ["A", "S", "D"]] { overlay.show(.grid(after: keys), expect: []) }
    }

    @Test("VoiceOver says once that a nudge begins, and none of its steps")
    func nudge() {
        let overlay = SpokenOverlay()
        var engine = GridEngine.nudging()
        let grid = OverlayFrame.grid(), start = OverlayFrame.grid(engine.snapshot, generation: 2)
        let step = OverlayFrame.grid(engine.nudgeRight(), generation: 3)
        let another = OverlayFrame.grid(GridEngine.nudging().snapshot, generation: 4)
        let nudge = "Nudge."

        overlay.show(grid, expect: [])
        overlay.show(start, expect: [nudge])
        overlay.show(step, expect: [nudge])
        #expect(step.spokenText.contains("Nudge · 1 point right ·"))
        #expect(!step.spokenText.contains("0.007"))

        #expect(start.nudge?.entryID != another.nudge?.entryID)
        overlay.show(another, expect: [nudge, nudge])
    }

    @Test("VoiceOver says the result of a search once, and none that was replaced before anybody saw it")
    func result() {
        let overlay = SpokenOverlay(), grid = OverlayFrame.grid()
        func result(_ state: OverlayGuidanceState) -> OverlayFrame {
            .grid(after: ["A", "S", "D"], pointerEffects: true)
                .with(\.guidance, OverlayGuidanceAnnotation(state: state, clicksAreOn: true))
        }
        let changed = result(.changed).statusText
        overlay.show(grid, expect: [])
        overlay.view.draw(result(.proposed), scale: 2)
        overlay.view.draw(result(.changed), scale: 2)
        #expect(overlay.heard.isEmpty, "The result is not on the screen yet")
        overlay.view.didAppear()
        #expect(overlay.heard == [changed])
        #expect(changed.hasPrefix("Target changed or covered · "))

        overlay.show(result(.changed), expect: [changed])
        // The next overlay is a new one for VoiceOver.
        overlay.view.clear()
        overlay.show(result(.noCandidate), expect: [changed])
    }

    @Test("In Free Mode, the directions are only in the panel")
    func freeMode() {
        let overlay = SpokenOverlay()
        var keys = FreeModeHeldKeys()
        func frame(_ generation: UInt64) -> OverlayFrame {
            .grid(.fullGrid, freeMode: OverlayFreeMode(keys), generation: generation, pointerEffects: true)
        }
        keys.heldDirections = [.up]
        let up = frame(1)
        keys.heldDirections = [.up, .right]
        let upRight = frame(2)

        overlay.show(up, expect: [])
        #expect(up.spokenText.contains(" · Move up · "))
        overlay.show(upRight, expect: [])
        #expect(upRight.spokenText.contains(" · Move up-right · "))
    }
}
