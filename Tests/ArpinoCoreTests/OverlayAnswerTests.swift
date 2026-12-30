import Testing
@testable import ArpinoCore

/// The overlay answers each frame: the frame is on screen, or it cannot be shown.
@Suite("What the overlay answers")
struct OverlayAnswerTests {
    @Test("The menu says that a mode is open as soon as its newest frame is on screen")
    func newestFrame() {
        let stage = RuntimeStage(displays: .twoDisplays)
        stage.holdFrames()
        stage.openGrid()
        stage.tap("A", "RightBracket")
        // The answers for the grid and for its row come late. The grid of the other display has none yet.
        #expect(stage.screen.answerNext(visible: true) && stage.screen.answerNext(visible: false))
        #expect(stage.frame?.geometry.display.id == 2 && stage.status == .ready)
        stage.showFrames()
        #expect(stage.status == .modeOpen)
    }

    /// Frames that come for different reasons.
    enum NewFrame: CaseIterable {
        case grid, row, search, suggestion, freeMode, labels

        /// Does what brings the frame. Its answer waits.
        func appear(on stage: RuntimeStage) throws {
            switch self {
            case .grid: break
            case .row: stage.openGrid()
            case .search, .suggestion:
                stage.openGrid()
                stage.tap("A", "Y")
                if self == .suggestion { stage.tap("H") } else { stage.press("H") }
            case .freeMode: stage.openGrid()
            case .labels: try stage.beginQuickMode()
            }
            stage.holdFrames()
            switch self {
            case .grid: stage.openGrid()
            case .row: stage.press("A")
            case .search: stage.release("H")
            case .suggestion: try stage.findButton()
            case .freeMode: stage.press("M")
            case .labels: try stage.controls.latest().find()
            }
        }
    }

    @Test("If the newest frame cannot be shown, the mode closes, because nobody would see what its keys do",
          arguments: NewFrame.allCases)
    func noDisplay(frame: NewFrame) throws {
        let stage = RuntimeStage(isGuided: true), runtime = stage.runtime
        try frame.appear(on: stage)
        stage.screen.answerAll(visible: false)
        stage.settle()
        #expect(stage.frame == nil && stage.status == .unavailable(.noDisplay))
        #expect(stage.press("S") == .passThrough && stage.guided.running.isEmpty)

        runtime.replaceEnvironment(stage.environment)
        #expect(stage.phase == .unavailable, "The person has to resume")
        stage.screen.answerAtOnce()
        runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: runtime.issueExplicitRecoveryToken())
        stage.expectAtRest()
    }
}
