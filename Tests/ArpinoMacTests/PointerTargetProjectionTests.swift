import AppKit
@preconcurrency import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// The overlay draws the selected cell, and the pointer output computes where the pointer goes. Both must mean the same
// place.

@MainActor
@Test("The mark is drawn exactly where the pointer goes, in the middle of the chosen cell, also on a second display")
func selectionIsDrawnWhereThePointerGoes() throws {
    // It stands to the right of the first display and a little higher. macOS counts `frame` from the top and
    // `screenFrame` from the bottom.
    let display = DisplayDescriptor(
        id: 42, frame: DesktopRect(x: 1_440, y: -320, width: 1_200, height: 800),
        screenFrame: DesktopRect(x: 1_440, y: 900, width: 1_200, height: 800), scaleFactor: 2)
    let primary = DisplayDescriptor(
        id: 1, frame: DesktopRect(x: 0, y: 0, width: 1_440, height: 900),
        screenFrame: DesktopRect(x: 0, y: 0, width: 1_440, height: 900))
    let environment = RuntimeEnvironment(
        configurationGeneration: 7,
        displaySnapshot: DisplaySnapshot(generation: 11, displays: [primary, display], mainDisplayID: primary.id),
        capability: Capability(generation: 17, hasPermission: true, clicksAreOn: true),
        theme: VisualTheme(.defaults, macOS: SystemAppearance(reduceMotion: true)))
    let geometry = OverlayGeometry(display: display)
    func frame(after keys: [String]) -> OverlayFrame {
        var engine = GridEngine()
        for key in keys { _ = engine.handle(.selectionKey(key)) }
        return OverlayFrame(
            presentationGeneration: 1, environment: environment, geometry: geometry, grid: engine.snapshot)
    }

    // Where the pointer goes.
    let target = geometry.desktopPoint(at: try #require(frame(after: ["T", "S", "D"]).reticle))
    let mouse = FakeMouse()
    let output = pointerOutput(mouse, authority: { pointerAuthority(displaySnapshot: environment.displaySnapshot) })
    #expect(output.perform(nativePointerRequest(plan: .moveOnly(target: target))) == [.posted])
    #expect(mouse.events.first?.location == CGPoint(x: target.x, y: target.y))

    // What the overlay draws.
    let panel = OverlayPanel(), view = OverlayView()
    panel.contentView = view
    let screen = NSRect(x: 1_440, y: 900, width: 1_200, height: 800)
    panel.setFrame(screen, display: true)
    #expect(panel.frame == screen && view.bounds.size == screen.size)
    func expectAtTheTarget(_ layer: CALayer?, within tolerance: Double, _ name: Comment) throws {
        let bounds = try #require(layer).bounds
        let center = view.canvas.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: layer)
        let drawn = panel.convertPoint(toScreen: view.convert(center, to: nil))
        #expect(abs(Double(drawn.x - screen.minX) - (target.x - display.frame.x)) <= tolerance, name)
        #expect(abs(Double(screen.maxY - drawn.y) - (target.y - display.frame.y)) <= tolerance, name)
    }
    // The letter that the person types at last. The pointer goes only to whole points, and the middle of a small cell
    // can lie between two of them.
    let cell = frame(after: ["T", "S"])
    view.draw(cell, scale: 2)
    let index = try #require(cell.layout.cells.firstIndex { $0.label == "D" })
    try expectAtTheTarget(try #require(view.drawing).labels.sublayers?[index], within: 0.5, "letter")
    view.draw(frame(after: ["T", "S", "D"]), scale: 2)
    try expectAtTheTarget(view.drawing?.root.layer(named: OverlayLayerName.reticle), within: 1e-6, "mark")
}
