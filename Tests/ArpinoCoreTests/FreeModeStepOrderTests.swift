import Testing
@testable import ArpinoCore

/// Only one step is on its way at a time. Everything else waits for its end, so nothing piles up.
@Suite("One step of Free Mode after the other")
struct FreeModeStepOrderTests {
    @Test("The time to the next step begins only when a step has ended")
    func oneStepAtATime() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        for moment in FreeModeStepMoment.allCases {
            stage.make(.move, at: moment) { #expect(stage.timers.steps.delays.isEmpty) }
        }
        #expect(stage.pointer.moves.count == FreeModeStepMoment.allCases.count && stage.timers.steps.delays.count == 1)
    }

    @Test("There is one timer for the next step, and only while a key asks for a step")
    func timer() {
        let stage = RuntimeStage(.steady), timers = stage.timers.steps
        stage.openFreeMode()
        #expect(timers.delays.isEmpty)
        stage.press("D")
        stage.press("Comma")
        #expect(timers.delays.count == 1)
        stage.release("D")
        stage.release("Comma")
        #expect(timers.delays.isEmpty)
        stage.press("D")
        stage.tap("Escape")
        #expect(timers.delays.isEmpty)
    }

    @Test("A timer that fires too late moves nothing", arguments: Change.allCases)
    func lateTimer(change: Change) throws {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.advance(by: .milliseconds(5))
        let late = try #require(stage.timers.steps.takeNext())
        change.happens(on: stage)
        stage.clock.update { $0 += Duration.milliseconds(5).nanoseconds }
        late()
        stage.settle()
        #expect(stage.pointer.requests.isEmpty)
        #expect(stage.frame?.content == change.content)
    }

    @Test("Return that comes during a step clicks after that step, and Free Mode closes",
          arguments: FreeModeStepKind.allCases, FreeModeStepMoment.allCases)
    func returnDuringStep(step: FreeModeStepKind, moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(step, at: moment) {
            for event in [KeyEvent.up(step.key), .down("Return"), .up("Return")] { stage.meanwhile(event) }
        }
        #expect(stage.pointer.primitives.suffix(2) == [.buttonDown(.primary), .buttonUp(.primary)])
        #expect(stage.pointer.primitives.filter(\.isPress).count == 1)
        stage.expectAtRest()
    }

    @Test("While the overlay still shows another key, the click of Return waits")
    func returnBeforeFrame() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("K")
        stage.holdFrames()
        stage.release("K")
        stage.tap("Return")
        #expect(stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click())
        stage.expectAtRest()
    }

    @Test("A new Free Mode moves nothing until the last step of the one before has ended",
          arguments: FreeModeStepMoment.allCases)
    func moveAfterModeBefore(moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: moment) {
            stage.closeAndOpenAgain()
            stage.meanwhile(.down("W"))
            #expect(stage.frame?.content == .freeMode && stage.timers.steps.delays.isEmpty)
        }
        let before = stage.pointer.location
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.location?.y == 94 && stage.pointer.location?.x == before?.x)
    }

    @Test("A new Free Mode scrolls nothing until the last step of the one before has ended",
          arguments: FreeModeStepMoment.allCases)
    func linesAfterModeBefore(moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.make(.move, at: moment) {
            stage.closeAndOpenAgain()
            stage.expectNoRequest { stage.meanwhile(.down("Comma")) }
        }
        #expect(stage.pointer.primitives.last == .lineScroll(.down) && stage.pointer.lineScrolls.count == 1)
    }

    @Test("A new Free Mode clicks nothing until the last step of the one before has ended",
          arguments: FreeModeStepMoment.allCases)
    func clickAfterModeBefore(moment: FreeModeStepMoment) {
        let stage = RuntimeStage(.steady), placeAtTheKey = Locked<DesktopPoint?>(nil)
        stage.openFreeMode()
        stage.make(.move, at: moment) {
            stage.closeAndOpenAgain()
            stage.expectNoRequest {
                stage.meanwhile(.down("Return"))
                stage.meanwhile(.up("Return"))
            }
            placeAtTheKey.value = stage.pointer.location
        }
        #expect(stage.pointer.primitives.suffix(2) == [.buttonDown(.primary), .buttonUp(.primary)])
        // The step can still go on after the key.
        #expect(stage.pointer.pressPlaces == [placeAtTheKey.value])
        stage.expectAtRest()
    }
}

extension FreeModeStepOrderTests {
    /// What has changed when a late timer fires.
    enum Change: CaseIterable, Sendable {
        case otherKeys, grid, closed, nextFreeMode

        var content: OverlayFrame.Content? {
            switch self {
            case .otherKeys, .nextFreeMode: .freeMode
            case .grid: .grid(.fullGrid)
            case .closed: nil
            }
        }

        func happens(on stage: RuntimeStage) {
            switch self {
            case .otherKeys: stage.press("S")
            case .grid: stage.tap("G")
            case .closed: stage.tap("Escape")
            case .nextFreeMode:
                stage.tap("Escape")
                stage.release("D")
                stage.openFreeMode()
                stage.press("S")
            }
        }
    }
}

private extension RuntimeStage {
    /// The person lets go of D, closes Free Mode and opens it again.
    func closeAndOpenAgain() {
        for event in [KeyEvent.up("D"), .down("Escape"), .up("Escape")] { meanwhile(event) }
        runtime.openFreeMode()
    }
}
