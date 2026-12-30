import Testing
@testable import ArpinoCore

/// Clicks, moves and scrolls of a session, in the two calls that the runtime makes: the kernel first takes a request,
/// and then posts it and answers.
extension KernelSession {
    /// The session's next click, move or scroll.
    func request(
        _ plan: PointerEffectPlan, completionPolicy: PointerEffectCompletionPolicy = .endSession,
        routedAt: UInt64? = nil
    ) -> PointerEffectRequest {
        let generations = nextGenerations()
        return PointerEffectRequest(
            effectID: "effect-\(generations.request)", session: token, generations: generations, plan: plan,
            completionPolicy: completionPolicy, routedAt: routedAt)
    }

    /// Starts a request without waiting for the answer. The kernel asks `checks` right before each event.
    func start(
        _ request: PointerEffectRequest, checks: RuntimeSubmissionChecks = RuntimeSubmissionChecks()
    ) throws -> Collector<PointerEffectAcknowledgement> {
        guard kernel.armPointerEffect(request) else { throw SessionRefused() }
        let answers = Collector<PointerEffectAcknowledgement>()
        kernel.performPointerEffect(request, checks: checks) { answers.append($0) }
        return answers
    }
}

extension SafetyKernel {
    /// Waits for the output, also while the answers to the runtime are held.
    func waitForTheOutput() { pointerOutputQueue.sync {} }

    /// Whether a mode is open, as the person notices it: Arpino then keeps the letters from the app in front.
    func hasOpenMode() -> Bool {
        let routing = press("A").routing
        release("A")
        return routing == .consume
    }
}

extension PointerEffectAcknowledgement {
    /// Everything was posted.
    var isComplete: Bool { outcome == .committed }

    /// Nothing reached macOS.
    static func refused(
        _ request: PointerEffectRequest, _ reason: PointerEffectRejection
    ) -> PointerEffectAcknowledgement {
        PointerEffectAcknowledgement(request: request, outcome: .rejected(reason))
    }

    /// Something went wrong on the way. No button is down now, but one may have been.
    static func failed(
        _ request: PointerEffectRequest, presses: Int = 0, moveHasFailed: Bool = false
    ) -> PointerEffectAcknowledgement {
        PointerEffectAcknowledgement(
            request: request, outcome: .failedAndCleaned, presses: presses, moveHasFailed: moveHasFailed)
    }
}

extension PointerEffectPlan {
    /// One click without a move. Most tests do not care where it is.
    static func click(button: PointerButton = .primary) -> PointerEffectPlan { .click(at: .somewhere, button: button) }
}

extension DesktopPoint {
    /// A place for the pointer. Points of macOS can be negative and lie between two pixels.
    static let somewhere = DesktopPoint(x: -25.5, y: 50.25)
}

/// What can be wrong with a request. Everything else in it fits the session.
enum Misfit: CaseIterable, Sendable {
    // It was made for something older.
    case settings, displays, permissions
    case noNumber

    func generations(request: UInt64) -> PointerEffectGenerations {
        PointerEffectGenerations(
            configuration: self == .settings ? 8 : 7, display: self == .displays ? 12 : 11,
            capability: self == .permissions ? 18 : 17, presentation: 4, request: self == .noNumber ? 0 : request)
    }
}

/// The parts of a drag.
enum DragPart: CaseIterable, Sendable {
    case press, move, release

    /// This step. For a move or a release, the button goes down first.
    func step(in session: KernelSession) throws -> PointerDragOperation {
        switch self {
        case .press: .begin(button: .primary)
        case .move: .move(owner: try session.pickUp(), target: .somewhere)
        case .release: .release(owner: try session.pickUp())
        }
    }
}
