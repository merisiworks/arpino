import Testing
@testable import ArpinoCore

/// On a busy Mac, nobody can always say whether the pointer has got to where Arpino sent it. A press carries its own
/// place, so a click on a plain spot needs no answer. Everything else does.
@Suite("Moves that macOS does not confirm")
struct UnconfirmedMoveTests {
    @Test("A click on a plain spot goes on and lands there, wherever the pointer is", arguments: [true, false])
    func plainSpot(arrives: Bool) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.confirmsNoMove(arrives: arrives)
        stage.tap("A", "Z")
        let all = [PointerEffectPrimitive].click(count: 2, at: middleOfRow)
        #expect(stage.pointer.primitives == (arrives ? all : Array(all.dropFirst())))
        #expect(stage.pointer.pressPlaces == [middleOfRow, middleOfRow] && stage.status == .ready)
        stage.expectAtRest()
    }

    @Test("In Continuous Grid, the next grid follows such a click")
    func continuousGrid() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.confirmsNoMove(arrives: false)
        stage.tap("B", "A", "Space")
        #expect(stage.pointer.pressPlaces == [middleOfRow])
        #expect(stage.frame?.stage == .fullGrid && stage.frame?.isContinuous == true)
    }

    /// Clicks that belong to a control or to a window. An app says what is at their place, and the pointer must be
    /// there first.
    enum ClickOnSomething: CaseIterable {
        case label, suggestion, windowGrid

        func happens(on stage: RuntimeStage) throws {
            switch self {
            case .label:
                try stage.openQuickMode()
                stage.confirmsNoMove(arrives: false)
                stage.tap("A", "Space")
                try stage.confirmControl()
            case .suggestion:
                stage.openGrid()
                stage.tap("A", "Y", "H")
                try stage.findButton()
                stage.confirmsNoMove(arrives: false)
                stage.tap("Space")
                try stage.confirmSuggestion()
            case .windowGrid:
                try stage.openWindowGrid()
                stage.confirmsNoMove(arrives: false)
                stage.tap("A", "Space")
            }
        }
    }

    @Test("A click on a control or in a window is not made, and the menu says why",
          arguments: ClickOnSomething.allCases)
    func somethingIsThere(click: ClickOnSomething) throws {
        let stage = RuntimeStage(isGuided: click == .suggestion)
        try click.happens(on: stage)
        #expect(stage.pointer.primitives.allSatisfy(\.isMove) && stage.status == .modeClosed(.pointerDidNotMove))
        stage.expectAtRest()
    }

    @Test("No key that comes next clicks or scrolls there", arguments: [
        ["A", "M", "Space"], ["A", "M", "Return"], ["A", "M", "Comma"], ["A", "M", "U"], ["A", "U"],
        ["M", "ArrowRight", "Space"], ["M", "ArrowRight", "ArrowDown", "Return"], ["A", "Y", "M", "D", "Space"],
    ], [true, false])
    func nextKeys(keys: [String], arrives: Bool) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.confirmsNoMove(arrives: arrives)
        keys.forEach { stage.tap($0) }
        #expect(stage.pointer.primitives.count == (arrives ? 1 : 0))
        #expect(stage.pointer.moves.count == stage.pointer.primitives.count)
        #expect(stage.status == .modeClosed(.pointerDidNotMove) && stage.frame == nil)
    }

    @Test("A drag ends and lets go of the item, and the menu says to look where it is", arguments: DragKind.allCases)
    func drag(kind: DragKind) {
        let stage = kind.begin()
        stage.confirmsNoMove(arrives: true)
        // In the grid, this chooses the destination. In Free Mode, it moves.
        for key in stage.frame?.freeMode == nil ? ["A", "S", "D"] : ["ArrowRight"] { stage.tap(key) }
        #expect(stage.pointer.primitives.suffix(2).first?.isMove == true)
        #expect(stage.pointer.events.last == .lastResort)
        #expect(stage.status == .modeClosed(.dragIsUncertain))
        stage.release(kind.key)
        stage.expectAtRest()
    }
}

private let middleOfRow = DesktopPoint(x: 720, y: 28)

private extension RuntimeStage {
    /// From now on, macOS does not say whether the pointer has moved.
    func confirmsNoMove(arrives: Bool) {
        pointer.decide { $0.primitive.isMove ? .isUnconfirmed(arrived: arrives) : .arrives }
    }
}
