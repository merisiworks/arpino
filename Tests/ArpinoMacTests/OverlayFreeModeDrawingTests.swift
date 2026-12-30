import AppKit
@testable import ArpinoCore
import Testing
@testable import ArpinoMac

/// How the overlay draws Free Mode: its mark, a badge and the status, without a grid.

/// The two marks that show where a drag took hold.
private let dragMarks = ["openLink", "tether"].map { "\(OverlayLayerName.freeModeDragOrigin).\($0)" }

/// Free Mode with its mark a quarter of the display from the left and three quarters from the top.
private func freeModeFrame(
    _ keys: FreeModeHeldKeys, origin: NormalizedGridPoint? = NormalizedGridPoint(x: 0.25, y: 0.75)
) -> OverlayFrame {
    .grid(.fullGrid, freeMode: OverlayFreeMode(keys, origin: origin))
}

@MainActor
@Test("The mark of Free Mode shows what the held keys do")
func freeModeMarkShowsTheHeldKeys() throws {
    func expectMark(
        _ symbol: String, _ color: OverlayColor, badge: String? = nil, isDrag: Bool = false,
        _ hold: (inout FreeModeHeldKeys) -> Void
    ) throws {
        var keys = FreeModeHeldKeys()
        hold(&keys)
        let frame = freeModeFrame(keys)
        let root = frame.layers()
        for name in [OverlayLayerName.freeModeMark] + (isDrag ? dragMarks : []) {
            let mark = try #require(root.layer(named: name))
            #expect(abs(mark.frame.midX - 256) < 0.001 && abs(mark.frame.midY - 480) < 0.001)
        }
        let text = root.layer(named: OverlayLayerName.freeModeMark + ".symbol") as? CATextLayer
        #expect(text?.string as? String == symbol)
        let ring = root.layer(named: OverlayLayerName.freeModeMark) as? CAShapeLayer
        #expect(ring?.strokeColor == frame.theme.color(color).cgColor)
        #expect((root.layer(named: OverlayLayerName.freeModeDragOrigin) != nil) == isDrag)
        try expectBadge(badge, in: root)
        #expect(root.layer(named: OverlayLayerName.grid) == nil)
        #expect(root.layer(named: OverlayLayerName.reticle) == nil)
    }

    try expectMark("•", .clickMark) { _ in }
    try expectMark("•", .clickMark) { $0.heldScrollDirections = [.down] }
    let arrows: [(Set<Direction>, String)] = [
        ([.up], "↑"), ([.down], "↓"), ([.left], "←"), ([.right], "→"),
        ([.up, .left], "↖"), ([.up, .right], "↗"), ([.down, .left], "↙"), ([.down, .right], "↘"),
        ([.up, .down, .right], "→"),
    ]
    for (directions, arrow) in arrows {
        try expectMark(arrow, .moveMark) { $0.heldDirections = directions }
    }
    // Opposite keys cancel out.
    try expectMark("•", .clickMark) { $0.heldDirections = [.up, .down] }

    let buttons: [(PointerButton, String)] = [
        (.primary, "1"), (.secondary, "2"), (.middle, "3"), (.back, "‹"), (.forward, "›"),
    ]
    #expect(buttons.map(\.0) == PointerButton.allCases)
    for (button, symbol) in buttons {
        try expectMark(symbol, .otherButtonMark, badge: "HOLDING") { $0.heldButton = button }
        try expectMark("◇", .dragMark, badge: "DRAGGING", isDrag: true) {
            $0.heldButton = button
            $0.heldDirections = [.left]
        }
    }
}

@MainActor
@Test("Without a mark, Free Mode still shows its badge and its status")
func freeModeWithoutAMark() throws {
    var keys = FreeModeHeldKeys()
    keys.heldButton = .primary
    keys.heldDirections = [.left]
    let frame = freeModeFrame(keys, origin: nil)
    let root = frame.layers()
    #expect(root.layer(named: OverlayLayerName.freeModeMark) == nil)
    #expect(root.layer(named: OverlayLayerName.freeModeDragOrigin) == nil)
    #expect(root.status?.string as? String == frame.visibleStatusText)
    try expectBadge("DRAGGING", in: root)

    // A drag with the drag key has its own words, and the badge names the mode.
    let drag = frame.with(\.dragStatus, [.state("Holding the item")]).layers()
    try expectBadge("FREE", in: drag)
    #expect(drag.status?.string as? String == "Holding the item")
}

@MainActor
@Test("Free Mode opens with its mark where the pointer is")
func freeModeMarkStartsAtThePointer() throws {
    let presenter = RecordingOverlayPresenter()
    let pointer = FakePointer()
    let runtime = AppRuntime(
        safetyKernel: SafetyKernel(
            monotonicNowNanoseconds: { 100 }, pointerEffectOutput: pointer, hasPermission: { true }),
        overlayPresenter: presenter, pointerLocation: { DesktopPoint(x: 720, y: 225) })
    runtime.start(environment: .oneDisplay())
    func press(_ key: String, _ phase: KeyPhase, _ modifiers: Set<KeyModifier> = []) {
        _ = runtime.handleKey(KeyEvent(physicalKey: key, phase: phase, modifiers: modifiers))
    }
    press("Space", .down, [.command, .shift])
    press("Space", .up)
    press("M", .down)
    press("Space", .down)
    press("W", .down)

    let frame = try #require(presenter.currentFrame)
    #expect(frame.freeMode?.origin == NormalizedGridPoint(x: 0.5, y: 0.25))
    let root = frame.layers()
    for name in [OverlayLayerName.freeModeMark] + dragMarks {
        let mark = try #require(root.layer(named: name))
        #expect(abs(mark.frame.midX - 512) < 0.0001 && abs(mark.frame.midY - 160) < 0.0001)
    }
    #expect(pointer.events.isEmpty && pointer.heldButtons.isEmpty)
}
