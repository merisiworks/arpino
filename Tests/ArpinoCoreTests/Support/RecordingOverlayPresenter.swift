import Testing
@testable import ArpinoCore

/// An overlay without a screen. It says at once that a frame is on screen, unless the test holds the answers. Like the
/// real one, it drops what comes after something newer.
final class RecordingOverlayPresenter: OverlayPresenting, Sendable {
    /// What has come, in order. The numbers are those of the frames and hides.
    enum Event: Equatable, Sendable {
        case presented(UInt64)
        /// The frame came too late to appear.
        case rejected(UInt64)
        case hidden(UInt64)
    }

    /// A frame that waits for the test to say whether it is on screen.
    struct HeldAnswer: Sendable {
        let frame: OverlayFrame
        fileprivate let completion: @Sendable (OverlayPresentationOutcome) -> Void

        fileprivate func give(visible: Bool) {
            let generation = frame.presentationGeneration
            completion(visible ? .presented(generation: generation) : .unavailable(generation: generation))
        }
    }

    private struct State {
        var frames: [OverlayFrame] = []
        var events: [Event] = []
        var newest: UInt64 = 0
        var hiddenThrough: UInt64 = 0
        var isVisible = false
        var isHeld: @Sendable (OverlayFrame) -> Bool = { _ in false }
        var heldAnswers: [HeldAnswer] = []
    }

    private let state = Locked(State())
    private let comingFrames = EventHooks<OverlayFrame>()
    private let onEvent: @Sendable (Event) -> Void
    /// A frame is about to come. With a `PausePoint`, a test can stop the runtime there.
    let beforePresent = Hook()
    /// The overlay is about to be hidden.
    let beforeHide = Hook()

    init(onEvent: @escaping @Sendable (Event) -> Void = { _ in }) { self.onEvent = onEvent }

    // MARK: What has come

    /// All frames that could appear, in order.
    var frames: [OverlayFrame] { state.value.frames }
    /// The last frame. Nil while the overlay is hidden.
    var currentFrame: OverlayFrame? { state.update { $0.isVisible ? $0.frames.last : nil } }
    var events: [Event] { state.value.events }
    var hides: [UInt64] { events.compactMap { if case .hidden(let generation) = $0 { generation } else { nil } } }

    // MARK: Answers

    /// From now on, the frames that fit wait for the test.
    func holdAnswers(for isHeld: @escaping @Sendable (OverlayFrame) -> Bool = { _ in true }) {
        state.update { $0.isHeld = isHeld }
    }

    /// From now on, each frame has its answer at once again. A frame that waits already still waits.
    func answerAtOnce() { holdAnswers { _ in false } }

    /// The oldest first. A hide leaves them here, because the real answer can already be on its way then.
    var heldAnswers: [HeldAnswer] { state.value.heldAnswers }

    /// Answers the oldest frame that waits. False if there is none.
    @discardableResult
    func answerNext(visible: Bool = true) -> Bool {
        let answer = state.update { $0.heldAnswers.isEmpty ? nil : $0.heldAnswers.removeFirst() }
        answer?.give(visible: visible)
        return answer != nil
    }

    /// Answers every frame that waits, and those that come because of it.
    func answerAll(visible: Bool = true) {
        while answerNext(visible: visible) {}
    }

    /// Runs the action once, right before the next frame that fits. What waits behind this frame does not count yet.
    func once(
        before fits: @escaping @Sendable (OverlayFrame) -> Bool, sourceLocation: SourceLocation = #_sourceLocation,
        _ action: @escaping @Sendable () -> Void
    ) {
        comingFrames.once(at: fits, sourceLocation: sourceLocation, action)
    }

    // MARK: What the runtime calls

    func present(_ frame: OverlayFrame, completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void) {
        beforePresent.pass()
        comingFrames.pass(frame)
        let answer = HeldAnswer(frame: frame, completion: completion)
        let generation = frame.presentationGeneration
        let (event, answersNow) = state.update { state -> (Event, Bool) in
            guard generation >= state.newest, generation > state.hiddenThrough else {
                state.events.append(.rejected(generation))
                return (.rejected(generation), false)
            }
            state.newest = generation
            state.isVisible = true
            state.frames.append(frame)
            state.events.append(.presented(generation))
            let isHeld = state.isHeld(frame)
            if isHeld { state.heldAnswers.append(answer) }
            return (.presented(generation), !isHeld)
        }
        onEvent(event)
        if answersNow { answer.give(visible: true) }
    }

    func hide(generation: UInt64) {
        beforeHide.pass()
        state.update { state in
            state.hiddenThrough = max(state.hiddenThrough, generation)
            if generation >= state.newest { state.isVisible = false }
            state.newest = max(state.newest, generation)
            state.events.append(.hidden(generation))
        }
        onEvent(.hidden(generation))
    }
}
