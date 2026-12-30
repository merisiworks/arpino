import AppKit
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// What guided selection draws on top of the grid.
@Suite("Guided selection in the overlay")
@MainActor
struct GuidanceOverlayTests {
    /// In the middle of the display, far away from the chosen cell.
    private static let control = CGRect(x: 648, y: 432, width: 144, height: 36)

    /// The grid after the choice of a cell. Arpino has looked at that control.
    private func frame(_ state: OverlayGuidanceState) -> OverlayFrame {
        let theme = VisualTheme(.defaults, macOS: SystemAppearance(reduceMotion: true))
        return OverlayFrame.grid(after: ["A", "Y"], theme: theme).with(\.guidance, OverlayGuidanceAnnotation(
            state: state, proposedPoint: NormalizedGridPoint(x: 0.5, y: 0.5),
            proposedControl: NormalizedGridRect(x: 0.45, y: 0.48, width: 0.1, height: 0.04), clicksAreOn: true))
    }

    @Test("A found control gets an outline, and the mark moves from the chosen point onto the control")
    func foundControl() throws {
        let frame = frame(.proposed), root = frame.layers(size: .oneDisplay)
        let outline = try #require(root.layer(named: OverlayLayerName.guidanceHalo) as? CAShapeLayer)
        #expect(outline.fillColor == nil, "The person sees what is in the control")
        let line = try #require(outline.path).boundingBoxOfPath
        #expect(line.contains(Self.control) && Self.control.insetBy(dx: -4, dy: -4).contains(line))
        let mark = try #require(root.layer(named: OverlayLayerName.reticle))
        #expect(mark.position == CGPoint(x: 720, y: 450))
        #expect(try #require(frame.reticle).position(in: root.bounds).x > 1_000, "The chosen point is somewhere else")
        #expect(frame.statusText.hasPrefix("Target found · Space to click"))
        #expect(root.labelCount == 16)
    }

    @Test("Without a control, nothing gets an outline, and the mark stays at the chosen point",
          arguments: [OverlayGuidanceState.searching, .nothingInCell, .noCandidate, .changed])
    func noControl(_ state: OverlayGuidanceState) throws {
        let frame = frame(state), root = frame.layers(size: .oneDisplay)
        #expect(root.layer(named: OverlayLayerName.guidanceHalo) == nil)
        #expect(frame.guidance?.proposedPoint == nil)
        let mark = try #require(root.layer(named: OverlayLayerName.reticle)).position
        let chosen = try #require(frame.reticle).position(in: root.bounds)
        #expect(abs(mark.x - chosen.x) < 0.5 && abs(mark.y - chosen.y) < 0.5)
        #expect(!frame.statusText.contains("Release to click"))
    }
}
