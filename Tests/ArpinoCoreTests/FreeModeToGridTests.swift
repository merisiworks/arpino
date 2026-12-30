import Testing
@testable import ArpinoCore

/// G opens the grid at once, and the grid gets the very next key. What Free Mode still has on its way ends first, and
/// only then the grid acts.
@Suite("G in Free Mode")
struct FreeModeToGridTests {
    @Test("G goes back to the grid, which works as always", arguments: ["D", "Comma", nil])
    func grid(heldKey: String?) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        if let heldKey { stage.press(heldKey) }
        stage.advance(by: .milliseconds(100))
        stage.tap("G")
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.timers.limits.delays.isEmpty)
        if let heldKey { #expect(stage.release(heldKey) == .consume, "its press belonged to Free Mode") }
        let events = stage.pointer.events.count
        stage.tap("A", "Y", "H")
        #expect(stage.pointer.primitives.dropFirst(events)
            == [.move(to: DesktopPoint(x: 1384, y: 21)), .buttonDown(.primary), .buttonUp(.primary)])
        stage.expectAtRest()
    }

    @Test("G opens a new grid on the display where the pointer is, whatever was chosen before")
    func newGrid() {
        let stage = RuntimeStage(displays: .twoDisplays)
        stage.openGrid()
        stage.tap("A", "Y", "PageDown", "V", "M")
        stage.pointer.location = DesktopPoint(x: 1_500, y: 100)
        stage.tap("G")
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry.display.id == 2)
        stage.tap("Space")
        #expect(stage.pointer.primitives.suffix(2) == .click())
    }

    @Test("While clicks are off, G goes back too")
    func clicksAreOff() {
        let stage = RuntimeStage(displays: .twoDisplays, clicksAreOn: false)
        stage.openFreeMode()
        stage.press("D")
        stage.pointer.location = DesktopPoint(x: 1_500, y: 100)
        stage.tap("G")
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.timers.limits.delays.isEmpty)
        #expect(stage.frame?.geometry.display.id == 2)
        stage.tap("A")
        #expect(stage.frame?.stage == .rowSelected)
    }

    // MARK: While a step is on its way

    @Test("While a step is on its way, the grid opens, and Free Mode begins nothing new", arguments: [
        (.preparing, 0), (.checked, 1), (.posted, 1), (.submitted, 1),
    ] as [(FakePointer.Moment, Int)])
    func nothingNew(moment: FakePointer.Moment, moves: Int) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.pointer.once(moment) {
            for key in ["Comma", "G", "Slash"] { stage.meanwhile(.down(key)) }
            #expect(stage.frame?.content == .grid(.fullGrid))
        }
        stage.advance(by: .milliseconds(110))
        #expect(stage.frame?.content == .grid(.fullGrid))
        #expect(stage.pointer.moves.count == moves && stage.pointer.events.count == moves)
    }

    @Test("The keys right after G mean the same as slow ones, and the click comes after the step",
          arguments: FreeModeStepKind.allCases, FreeModeStepMoment.allCases)
    func nextKeys(step: FreeModeStepKind, moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: moment) {
            stage.meanwhile(.down("G"))
            stage.meanwhile(.down("A"))
            stage.meanwhile(.up(step.key))
            stage.typeMeanwhile("Y", "Return")
            #expect(stage.frame?.stage == .resolved)
        }
        #expect(stage.pointer.primitives.suffix(3) == .click(at: middleOfCellAY))
        let steps = stage.pointer.events.dropLast(3).filter { !step.fits($0) }
        #expect(steps.allSatisfy(FreeModeStepKind.lines.fits), "only the lines that came before the smooth scroll")
        stage.expectAtRest()
    }

    @Test("Free Mode can open again at once. Its keys count, and they move the pointer after the old step")
    func freeModeAgain() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: .checked) {
            stage.typeMeanwhile("G")
            stage.meanwhile(.up("D"))
            stage.typeMeanwhile("M")
            stage.meanwhile(.down("S"))
        }
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves == [DesktopPoint(x: 106, y: 100), DesktopPoint(x: 106, y: 106)])
    }

    @Test("The drag key right after G picks an item up in the grid, after the old step")
    func dragKeyInGrid() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: .checked) {
            stage.typeMeanwhile("G", "U", "A", "Y", "H", "U")
            #expect(stage.pointer.heldButtons.isEmpty)
        }
        #expect(stage.pointer.moves.prefix(2) == [
            DesktopPoint(x: 106, y: 100), DesktopPoint(x: 1384, y: 21),
        ])
        #expect(stage.pointer.heldButtons == [.primary])
    }

    @Test("Escape right after G closes the grid", arguments: [
        .preparing, .checked, .posted, .submitted,
    ] as [FakePointer.Moment])
    func escape(moment: FakePointer.Moment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.pointer.once(moment) {
            stage.meanwhile(.down("G"))
            stage.meanwhile(.down("Escape"))
            #expect(stage.frame == nil)
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.frame == nil)
        stage.expectAtRest()
    }

    @Test("If macOS does not confirm the last step of Free Mode, the grid stays open all the same")
    func unconfirmedStep() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.pointer.decide { _ in .isUnconfirmed(arrived: true) }
        stage.pointer.once(.checked) { stage.meanwhile(.down("G")) }
        stage.advance(by: .milliseconds(10))
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    @Test("If the person clicks with the mouse while the last step is on its way, the grid closes")
    func mouseClick() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: .checked) {
            stage.typeMeanwhile("G", "A")
            stage.runtime.mouseButtonPressed()
            #expect(stage.frame == nil)
        }
        stage.expectAtRest()
    }

    // MARK: While the button of a drag comes up

    /// For G while the button key is still down, see `ModeChangeTests`.
    @Test("If G comes while the button key lets go, the grid opens after the drop, and the next keys count in it",
          arguments: FakePointer.Moment.allCases)
    func buttonKeyLetsGo(moment: FakePointer.Moment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(moment, of: \.primitive.isRelease) {
            stage.typeMeanwhile("G", "A", "Y", "Return")
            #expect(stage.pointer.requests.isEmpty)
        }
        stage.release("Space")
        #expect(stage.pointer.primitives
            == [.buttonDown(.primary), .buttonUp(.primary)] + .click(at: middleOfCellAY))
        stage.expectAtRest()
    }

    @Test("If the button cannot be let go, everything closes, and the keys after G do nothing")
    func failedRelease() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.decide { $0.primitive.isRelease ? .isRefused : .arrives }
        stage.pointer.once(.preparing, of: \.primitive.isRelease) { stage.typeMeanwhile("G", "A", "Y", "Return") }
        stage.release("Space")
        #expect(stage.frame == nil && stage.pointer.primitives == [.buttonDown(.primary)])
    }

    // MARK: The heartbeat

    @Test("If the main thread hangs, the way back to the grid gives it no more time")
    func hangingMainThread() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.mainThreadHangs.value = true
        // The kernel waits a second for the next report.
        stage.advance(by: .milliseconds(800))
        stage.tap("G")
        #expect(stage.frame?.content == .grid(.fullGrid))
        stage.advance(by: .milliseconds(300))
        #expect(stage.frame == nil && stage.status == .unavailable(.runtimeHeartbeatStalled))
    }
}

/// Where Return clicks after A and Y.
private let middleOfCellAY = DesktopPoint(x: 1395, y: 28)
