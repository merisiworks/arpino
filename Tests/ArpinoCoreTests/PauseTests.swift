import Testing
@testable import ArpinoCore

/// Pause is the one command that always helps. Whatever goes on, Arpino stops, closes what is open and lets go of every
/// button, and nothing starts again by itself.
@Suite("Pause")
struct PauseTests {
    /// What goes on when the person chooses Pause.
    enum Moment: CaseIterable {
        case ready, modeOpen, buttonHeld
        /// macOS has the press, and the kernel does not know it yet.
        case pressOnItsWay
        // In these, macOS has refused to let go of the button.
        case releaseWarning, paused, unavailable

        var hasButton: Bool { self != .ready && self != .modeOpen }
        /// A failure keeps its own words.
        var status: RuntimeStatus { self == .unavailable ? .unavailable(.systemSessionUnavailable) : .paused }

        /// Runs the action at this moment on a stage of its own.
        func make(_ action: @escaping @Sendable (RuntimeStage) -> Void) -> RuntimeStage {
            if self == .pressOnItsWay { return ClickStep.firstPress.make(at: .posted, action) }
            let stage = hasButton ? DragKind.buttonKey.begin() : RuntimeStage()
            if self != .buttonHeld { stage.pointer.decide(.refusal) }
            switch self {
            case .modeOpen: stage.openGrid()
            case .releaseWarning: stage.tap("Escape")
            case .paused: stage.runtime.setPaused(true)
            case .unavailable: stage.runtime.handleSafetyFailure(.systemSessionUnavailable)
            case .ready, .buttonHeld, .pressOnItsWay: break
            }
            stage.settle()
            action(stage)
            return stage
        }
    }

    /// What macOS says when Arpino lets go of a button.
    enum Answer: CaseIterable { case confirmation, refusal, silence }

    @Test("Pause stops Arpino whatever goes on, and a second Pause asks again for a button that macOS has not let go",
          arguments: Moment.allCases, Answer.allCases)
    func pause(at moment: Moment, answer: Answer) {
        let stage = moment.make { stage in
            stage.pointer.decide(answer)
            stage.runtime.setPaused(true)
        }
        stage.settle()
        let mayBeDown = moment.hasButton && answer != .confirmation
        #expect(stage.status == moment.status && stage.frame == nil)
        #expect(stage.releaseIsUnconfirmed == mayBeDown)
        #expect(stage.pointer.heldButtons == (mayBeDown ? [.primary] : []))
        // Space held the button. Its release still belongs to Arpino, and the next press goes to the app in front.
        stage.release("Space")
        #expect(stage.press("Space", [.shift, .command]) == .passThrough)
        #expect(stage.release("Space") == .passThrough)

        stage.pointer.decide(.confirmation)
        stage.runtime.setPaused(true)
        stage.settle()
        #expect(stage.pointer.heldButtons.isEmpty && !stage.releaseIsUnconfirmed)
        #expect(stage.status == moment.status && stage.phase != .ready, "Only a Resume starts Arpino again")

        let runtime = stage.runtime
        runtime.replaceEnvironment(stage.environment, explicitRecoveryToken: runtime.issueExplicitRecoveryToken())
        runtime.setPaused(false)
        stage.expectAtRest()
        stage.openGrid()
        #expect(stage.frame?.stage == .fullGrid)
    }

    @Test("Until macOS answers, the button may still be held. A late answer lets it go once and starts nothing",
          arguments: Moment.allCases.filter { $0.hasButton && $0 != .pressOnItsWay })
    func lateAnswer(at moment: Moment) {
        let answer = PausePoint()
        let stage = moment.make { stage in
            stage.pointer.decide(.confirmation)
            stage.pointer.once(.posted, of: { $0.isCleanup }) { answer.stop() }
            stage.runtime.setPaused(true)
        }
        #expect(answer.waitUntilReached())
        #expect(stage.phase != .ready && stage.releaseIsUnconfirmed)
        stage.runtime.setPaused(true)
        #expect(stage.releaseIsUnconfirmed)

        answer.resume()
        stage.settle()
        #expect(stage.pointer.primitives == .click() && !stage.releaseIsUnconfirmed)
        #expect(stage.status == moment.status && stage.phase != .ready)
    }
}

private extension FakePointer {
    /// What macOS says to every release from now on.
    func decide(_ answer: PauseTests.Answer) {
        decide { event in
            guard event.primitive.isRelease else { return .arrives }
            return switch answer {
            case .confirmation: .arrives
            case .refusal: .isRefused
            case .silence: .isUnconfirmed(arrived: false)
            }
        }
    }
}
