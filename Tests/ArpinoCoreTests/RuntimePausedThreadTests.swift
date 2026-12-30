import Testing
@testable import ArpinoCore

/// macOS can pause any thread at any moment. Here the thread that asks the kernel for a click or a move stays paused
/// until that is over. What the runtime does next must not depend on this thread.
@Suite("Paused threads")
struct RuntimePausedThreadTests {
    @Test("The drag key picks up its item although the thread that asked for the first move is paused")
    func pickup() {
        let stage = RuntimeStage(kernel: LateReturningKernel.init)
        stage.openGrid()
        stage.tap("U", "A", "Y", "H", "U")
        #expect(stage.frame?.dragPhase == "Holding the item")
        #expect(stage.pointer.heldButtons == [.primary])
    }

    @Test("Continuous Grid shows the next grid although the thread that asked for the click is paused")
    func nextGrid() {
        let stage = RuntimeStage(kernel: LateReturningKernel.init)
        stage.openGrid()
        stage.tap("B", "A", "Y", "H")
        #expect(stage.frame?.stage == .fullGrid && stage.frame?.isContinuous == true)
        stage.tap("A", "Y", "H")
        let click = [PointerEffectPrimitive].click(at: DesktopPoint(x: 1384, y: 21))
        #expect(stage.pointer.primitives == click + click)
    }
}

/// The real kernel, except that the call for an effect returns only after the effect has been answered.
private final class LateReturningKernel: WrappedSafetyKernel, Sendable {
    let kernel: SafetyKernel
    init(_ kernel: SafetyKernel) { self.kernel = kernel }

    func performPointerEffect(
        _ request: PointerEffectRequest, checks: RuntimeSubmissionChecks,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) {
        let answer = Collector<PointerEffectAcknowledgement>()
        kernel.performPointerEffect(request, checks: checks) {
            completion($0)
            answer.append($0)
        }
        #expect(answer.waitForCount(1))
    }
}
