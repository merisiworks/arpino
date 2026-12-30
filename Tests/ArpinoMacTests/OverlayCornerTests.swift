import AppKit
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// Each of them has its usual corner, and leaves it only if it would cover something that the person aims with.
@Suite("Where the status and the badge lie")
@MainActor
struct OverlayCornerTests {
    private nonisolated static let displays = [
        CGSize(width: 1_024, height: 640), CGSize(width: 1_280, height: 800), .oneDisplay,
        CGSize(width: 2_560, height: 1_440),
    ]
    private static let longStatus = "Holding the item · Release U to drop it at the mark · Choose the destination,"
        + " or M for Free Mode · Escape releases it here"
    private let keys = GridKeyMatrix.defaults.keys

    private func corner(of card: CALayer?, in tree: CALayer) throws -> OverlayCorner {
        let card = try #require(card), place = tree.convert(card.bounds, from: card)
        return switch (place.midY < tree.bounds.midY, place.midX < tree.bounds.midX) {
        case (true, true): .topLeft
        case (true, false): .topRight
        case (false, true): .bottomLeft
        case (false, false): .bottomRight
        }
    }

    private func statusCorner(in tree: CALayer) throws -> OverlayCorner { try corner(of: tree.statusCard, in: tree) }
    private func badgeCorner(in tree: CALayer) throws -> OverlayCorner {
        try corner(of: tree.layer(named: OverlayLayerName.badge), in: tree)
    }

    /// The marks and the letters that the person aims with stay visible, and both cards are completely on the display.
    private func expectNothingCovered(
        in tree: CALayer, _ comment: @autoclosure () -> Comment? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        func place(of layer: CALayer) -> CGRect {
            // A line has no size of its own.
            let line = layer.bounds.isEmpty ? (layer as? CAShapeLayer)?.path?.boundingBoxOfPath : nil
            return tree.convert(line ?? layer.bounds, from: layer)
        }
        let cards = [tree.statusCard, tree.layer(named: OverlayLayerName.badge)].compactMap { $0.map(place(of:)) }
        let marks = [
            OverlayLayerName.reticle, OverlayLayerName.nudgeCrosshair, OverlayLayerName.guidanceHalo,
            OverlayLayerName.freeModeMark, OverlayLayerName.freeModeDragOrigin + ".openLink", OverlayLayerName.loupe,
        ].compactMap(tree.layer(named:))
        let labels = tree.layer(named: OverlayLayerName.labels)?.sublayers ?? []
        let covered = (marks + labels).filter { thing in cards.contains { $0.intersects(place(of: thing)) } }
        #expect(covered.isEmpty, comment(), sourceLocation: sourceLocation)
        #expect(!cards.isEmpty && cards.allSatisfy(tree.bounds.contains), comment(), sourceLocation: sourceLocation)
        #expect(cards.count < 2 || !cards[0].intersects(cards[1]), comment(), sourceLocation: sourceLocation)
    }

    // MARK: One target after another

    @Test("At each step to a target near an edge, the status and the badge cover no letter and no mark",
          arguments: displays, [false, true])
    func everyStep(display: CGSize, hasLongStatus: Bool) throws {
        for row in [0, 14, 15] {
            for column in [0, 15] {
                for point in 0..<16 {
                    let overlay = try TypingOverlay(reduceMotion: true, size: display)
                    overlay.change = {
                        $0.with(\.clicksAreOn, true)
                            .with(\.dragStatus, hasLongStatus ? [.state(Self.longStatus)] : nil)
                    }
                    for key in [row, column, point] {
                        try overlay.send(.selectionKey(keys[key]))
                        expectNothingCovered(in: overlay.drawing.root, "\([row, column, point]) after \(key)")
                    }
                    _ = overlay.engine.beginNudge()
                    try overlay.draw()
                    #expect(overlay.drawing.root.layer(named: OverlayLayerName.nudgeCrosshair) != nil)
                    expectNothingCovered(in: overlay.drawing.root, "\([row, column, point]) with a nudge")
                }
            }
        }
    }

    @Test("The status leaves its corner once, stays away until the target is chosen, and then comes back")
    func statusMovesOnce() throws {
        let overlay = try TypingOverlay(reduceMotion: true)
        overlay.change = { $0.with(\.clicksAreOn, true) }
        try overlay.draw()
        #expect(try statusCorner(in: overlay.drawing.root) == .bottomRight)

        // The last row lies below the usual place of the status. The first cell of that row does not.
        for event in [GridEvent.selectionKey(keys[15]), .selectionKey(keys[0]), .selectionKey(keys[5]), .undo, .undo,
                      .selectionKey(keys[0]), .selectionKey(keys[5])] {
            try overlay.send(event)
            #expect(try statusCorner(in: overlay.drawing.root) == .topRight)
        }
        overlay.engine.startOver()
        try overlay.draw()
        #expect(try statusCorner(in: overlay.drawing.root) == .bottomRight)
        for key in [0, 15, 5] {
            try overlay.send(.selectionKey(keys[key]))
            #expect(try statusCorner(in: overlay.drawing.root) == .bottomRight)
        }
    }

    @Test("After the overlay was hidden, the status is in its usual corner again")
    func hide() throws {
        let overlay = try TypingOverlay(typing: [keys[15], keys[0]], reduceMotion: true)
        #expect(try statusCorner(in: overlay.drawing.root) == .topRight)
        overlay.view.clear()
        try overlay.draw()
        #expect(try statusCorner(in: overlay.drawing.root) == .bottomRight)
    }

    @Test("The badge makes room for the target, and a nudge away from there does not bring it back")
    func badgeMovesOnce() throws {
        let overlay = try TypingOverlay(typing: [keys[0], keys[0], keys[7]], reduceMotion: true)
        let moved = try badgeCorner(in: overlay.drawing.root)
        #expect(moved != .topLeft)
        expectNothingCovered(in: overlay.drawing.root, "at the target")
        _ = overlay.engine.beginNudge()
        for _ in 0..<40 {
            try overlay.nudge(.right, by: 10)
            expectNothingCovered(in: overlay.drawing.root, "during the nudge")
            #expect(try badgeCorner(in: overlay.drawing.root) == moved)
        }
        // Any other target has the badge at the top left.
        overlay.engine.startOver()
        try overlay.draw()
        for key in [5, 5, 5] { try overlay.send(.selectionKey(keys[key])) }
        #expect(try badgeCorner(in: overlay.drawing.root) == .topLeft)
    }

    @Test("A nudge through the corner of the status moves it once, and never back", arguments: [false, true])
    func nudgeThroughTheStatus(hasLongStatus: Bool) throws {
        let overlay = try TypingOverlay(reduceMotion: true, size: .oneDisplay)
        overlay.change = {
            $0.with(\.clicksAreOn, true).with(\.dragStatus, hasLongStatus ? [.state(Self.longStatus)] : nil)
        }
        // Above the usual place of the status.
        for key in [13, 15, 5] { try overlay.send(.selectionKey(keys[key])) }
        _ = overlay.engine.beginNudge()
        try overlay.draw()
        var corners = [try statusCorner(in: overlay.drawing.root)]
        #expect(corners == [.bottomRight])
        for direction in Array(repeating: Direction.down, count: 20) + Array(repeating: .up, count: 20) {
            try overlay.nudge(direction, by: 9)
            expectNothingCovered(in: overlay.drawing.root, "during the nudge")
            let corner = try statusCorner(in: overlay.drawing.root)
            if corner != corners.last { corners.append(corner) }
        }
        #expect(corners.count == 2)
    }

    // MARK: Other things on the display

    @Test("The status and the badge leave a suggestion visible, in every corner", arguments: displays)
    func suggestion(display: CGSize) throws {
        for (x, y) in [(0.01, 0.03), (0.9, 0.03), (0.01, 0.95), (0.9, 0.95)] {
            let control = NormalizedGridRect(x: x, y: y, width: 0.08, height: 0.03)
            let overlay = try TypingOverlay(reduceMotion: true, size: display)
            for key in [7, 7, 7] { try overlay.send(.selectionKey(keys[key])) }
            overlay.change = {
                $0.with(\.guidance, .init(
                    state: .proposed, proposedPoint: control.center, proposedControl: control, clicksAreOn: true))
            }
            try overlay.draw()
            #expect(overlay.drawing.root.layer(named: OverlayLayerName.guidanceHalo) != nil)
            expectNothingCovered(in: overlay.drawing.root, "at \(x), \(y)")
        }
    }

    @Test("A suggestion as large as the window leaves the status and the badge in their usual corners")
    func largeSuggestion() throws {
        let overlay = try TypingOverlay(reduceMotion: true, size: .oneDisplay)
        for key in [7, 7, 7] { try overlay.send(.selectionKey(keys[key])) }
        overlay.change = {
            $0.with(\.guidance, .init(
                state: .proposed, proposedPoint: .init(x: 0.5, y: 0.5),
                proposedControl: .init(x: 0, y: 0, width: 1, height: 1), clicksAreOn: true))
        }
        try overlay.draw()
        #expect(try statusCorner(in: overlay.drawing.root) == .bottomRight)
        #expect(try badgeCorner(in: overlay.drawing.root) == .topLeft)
    }

    @Test("The status makes room for the loupe before it opens, and stays there while it is open and after it")
    func loupe() async throws {
        // The cell itself does not touch the usual place of the status, as the overlay without a loupe shows.
        let without = try LoupeFixture(magnification: nil, reduceMotion: true)
        defer { without.finish() }
        without.draw("RY")
        #expect(try statusCorner(in: without.drawing.root) == .bottomRight)

        let loupe = try LoupeFixture(magnification: 2.5, reduceMotion: true)
        defer { loupe.finish() }
        loupe.draw("R")
        #expect(try statusCorner(in: loupe.drawing.root) == .bottomRight)
        loupe.draw("RY")
        let moved = try #require(loupe.drawing.root.statusCard).frame
        #expect(try statusCorner(in: loupe.drawing.root) == .topRight)
        await loupe.expectRequests(1)
        await loupe.showPicture()
        #expect(loupe.drawing.root.statusCard?.frame == moved)
        expectNothingCovered(in: loupe.drawing.root)
        loupe.draw("RYA")
        #expect(try statusCorner(in: loupe.drawing.root) == .topRight)
    }

    @Test("In Free Mode the status is at the top right and the badge at the top left, unless the mode opened there")
    func freeMode() throws {
        var held = FreeModeHeldKeys()
        held.heldButton = .primary
        held.heldDirections = [.left]
        for (x, y, status, badge) in [
            (0.5, 0.5, OverlayCorner.topRight, OverlayCorner.topLeft), (0.98, 0.02, .bottomRight, .topLeft),
            (0.02, 0.02, .topRight, .bottomLeft),
        ] {
            let frame = OverlayFrame.grid(
                .fullGrid, freeMode: OverlayFreeMode(held, origin: NormalizedGridPoint(x: x, y: y)),
                pointerEffects: true)
            // It is the same if the grid had them in other corners.
            let afterTheGrid = try TypingOverlay(typing: [keys[15], keys[0], keys[0]], reduceMotion: true)
            afterTheGrid.view.show(frame)
            for tree in [frame.layers(size: .oneDisplay), afterTheGrid.drawing.root] {
                expectNothingCovered(in: tree, "opened at \(x), \(y)")
                #expect(try statusCorner(in: tree) == status)
                #expect(try badgeCorner(in: tree) == badge)
            }
        }
    }

    @Test("The status of Free Mode leaves its corner if the camera housing would hide a part of it",
          arguments: [1_024.0, 1_147, 1_280, 1_512], [14.0, 28])
    func cameraHousing(width: Double, fontSize: Double) throws {
        // The display of a MacBook Pro at its usual size, and with larger text in System Settings.
        let share = width / 1_512, size = CGSize(width: width, height: 982 * share)
        let housing = CGRect(x: 664 * share, y: 0, width: 184 * share, height: 32 * share)
        let display = DisplayDescriptor(
            id: 1, frame: DesktopRect(x: 0, y: 0, width: size.width, height: size.height),
            cameraHousing: DesktopRect(x: housing.minX, y: 0, width: housing.width, height: housing.height))
        let freeMode = OverlayFreeMode(
            FreeModeHeldKeys(), origin: NormalizedGridPoint(x: 0.5, y: 0.5),
            keyHint: OverlayFreeMode.keyHint(for: .defaults), closesAfterSeconds: 10)
        let frame = OverlayFrame.grid(
            .fullGrid, freeMode: freeMode, theme: try .with(["appearance.fontSize": JSONValue(fontSize)]),
            pointerEffects: true)
        let usual = try #require(frame.layers(size: size).statusCard).frame
        let place = try #require(
            frame.with(\.geometry, OverlayGeometry(display: display)).layers(size: size).statusCard).frame
        #expect(!place.intersects(housing))
        #expect((place == usual) == !usual.intersects(housing))
    }

    @Test("In Free Mode, the status and the badge leave the place where the pointer has stopped, and do not come back")
    func pointerInFreeMode() throws {
        let view = OverlayView(size: .oneDisplay)
        // Only a held button brings the badge.
        var held = FreeModeHeldKeys()
        held.heldButton = .primary
        let frame = OverlayFrame.grid(
            .fullGrid, freeMode: OverlayFreeMode(held, origin: NormalizedGridPoint(x: 0.5, y: 0.5)),
            pointerEffects: true)
        for (x, y, status, badge) in [
            (720.0, 450.0, OverlayCorner.topRight, OverlayCorner.topLeft), (1_300, 20, .bottomRight, .topLeft),
            (720, 450, .bottomRight, .topLeft), (30, 20, .bottomRight, .bottomLeft),
            (1_300, 880, .topRight, .bottomLeft),
        ] {
            view.draw(frame, scale: 2, pointer: CGPoint(x: x, y: y))
            let tree = try #require(view.drawing).root
            #expect(try statusCorner(in: tree) == status, "The pointer is at \(x), \(y)")
            #expect(try badgeCorner(in: tree) == badge, "The pointer is at \(x), \(y)")
            expectNothingCovered(in: tree)
        }
    }

    @Test("In a window that leaves no room beside it, the status covers no letter and no mark either",
          arguments: [[0, 0, 0], [15, 15, 15], [15, 0, 3], [0, 15, 3]])
    func windowWithoutRoom(target: [Int]) throws {
        // As high as the display below the menu bar.
        let overlay = try TypingOverlay(
            reduceMotion: true, window: NormalizedGridRect(x: 0, y: 0.04, width: 1, height: 0.96), size: .oneDisplay)
        for key in target {
            try overlay.send(.selectionKey(keys[key]))
            #expect(overlay.drawing.root.statusCard?.superlayer === overlay.drawing.window)
            expectNothingCovered(in: overlay.drawing.root, "\(target) after \(key)")
        }
    }

    // MARK: The whole grid

    enum WholeGridStatus: CaseIterable {
        case step, clicksOff, continuous, drag

        @MainActor
        var frame: OverlayFrame {
            var engine = GridEngine()
            if self == .continuous { _ = engine.handle(.toggleContinuousGrid) }
            return OverlayFrame.grid(engine.snapshot, pointerEffects: self != .clicksOff)
                .with(\.gridRepeatKeyName, "Return")
                .with(\.dragStatus, self == .drag ? [.state(longStatus)] : nil)
        }
    }

    @Test("The status of the whole grid lies between two rows of labels on every display, and covers none of them",
          arguments: displays, WholeGridStatus.allCases)
    func betweenTheRows(display: CGSize, status: WholeGridStatus) throws {
        let frame = status.frame, tree = frame.layers(size: display)
        expectNothingCovered(in: tree)
        let text = try #require(tree.status)
        #expect(text.shownText == frame.visibleStatusText)
        #expect(text.fontSize >= 11 && text.fontSize <= CGFloat(frame.theme.fontSize))
        expectTextFits(text)
        let place = try #require(tree.statusCard).frame
        #expect(abs(place.midY - display.height * 15 / 16) < 1)
        let lastLabel = try #require(tree.layer(named: OverlayLayerName.labels)?.sublayers?.last).frame
        #expect(abs(place.maxX - lastLabel.maxX) <= 0.5, "\(place.maxX), \(lastLabel.maxX)")
    }

    @Test("The status of the whole grid leaves the mark of the last click visible while the repeat key is down",
          arguments: displays)
    func repeatedTarget(display: CGSize) throws {
        var engine = GridEngine()
        _ = engine.handle(.toggleContinuousGrid)
        for (y, corner) in [(0.5, OverlayCorner.bottomRight), (15.0 / 16, .topRight)] {
            let frame = OverlayFrame.grid(engine.snapshot, pointerEffects: true).with(\.gridRepeat, .init(
                target: .init(x: 0.95, y: y), action: .primaryClick, keyName: "Return"))
            let tree = frame.layers(size: display)
            expectNothingCovered(in: tree)
            #expect(try statusCorner(in: tree) == corner)
        }
    }
}
