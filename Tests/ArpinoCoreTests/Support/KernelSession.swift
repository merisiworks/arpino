import Foundation
import Testing
@testable import ArpinoCore

// The safety kernel without the runtime. A test opens a session and asks for clicks and drags, as the runtime does.

struct SessionRefused: Error {}

extension SafetyKernel {
    /// Opens a mode, as the runtime does it.
    @discardableResult
    func open(_ mode: SessionMode) throws -> SessionToken {
        guard let session = openSession(mode, mode == .quick ? .window : .display, .testing)
        else { throw SessionRefused() }
        return session
    }

    /// Starts an armed request. The kernel's answers arrive in the collector. `isWanted` is the runtime's own check
    /// right before each event.
    func startPointerEffect(
        _ request: PointerEffectRequest, isWanted: @escaping @Sendable () -> Bool = { true }
    ) -> Collector<PointerEffectAcknowledgement> {
        let answers = Collector<PointerEffectAcknowledgement>()
        performPointerEffect(request, checks: RuntimeSubmissionChecks(isCurrent: isWanted)) { answers.append($0) }
        return answers
    }

    /// Quits, and waits for the kernel's answer.
    func shutDown() throws -> SafetyKernelShutdownResult {
        let result = Collector<SafetyKernelShutdownResult>()
        prepareForShutdown { result.append($0) }
        return try result.first()
    }
}

extension PointerEffectLease {
    /// The displays, settings and permissions of `pointerGenerations`.
    static let testing = PointerEffectLease(
        configurationGeneration: 7, displayGeneration: 11, capabilityGeneration: 17)
}

/// What was current when a request was made.
func pointerGenerations(request: UInt64) -> PointerEffectGenerations {
    PointerEffectGenerations(
        configuration: 7, display: 11, capability: 17, presentation: 4, request: request)
}

/// A kernel with an open session, and the steps that a test asks for. A test uses it on one thread at a time.
class KernelSession: @unchecked Sendable {
    let kernel: SafetyKernel
    let clock: Locked<UInt64>
    private(set) var token: SessionToken
    private var steps: UInt64 = 0

    init(
        kernel: SafetyKernel, keyMap: KeyMap = .testing(), freeMode: Bool = true, clock: Locked<UInt64> = Locked(100)
    ) throws {
        self.kernel = kernel
        self.clock = clock
        kernel.start()
        kernel.setKeyMap(keyMap)
        token = try kernel.open(freeMode ? .free : .grid)
    }

    convenience init(
        output: any PointerEffectOutput, clock: Locked<UInt64> = Locked(100),
        hasPermission: @escaping @Sendable () -> Bool = { true }
    ) throws {
        try self.init(
            kernel: SafetyKernel(
                monotonicNowNanoseconds: { clock.value }, pointerEffectOutput: output, hasPermission: hasPermission),
            clock: clock)
    }

    /// Opens the next session after the first one has ended.
    func reopen() throws { token = try kernel.open(.free) }

    /// What is current for the session's next request.
    func nextGenerations() -> PointerEffectGenerations {
        steps += 1
        return pointerGenerations(request: steps)
    }

    // MARK: Clicks, moves and scrolls

    /// Performs one, and waits for the kernel's answer.
    func perform(
        _ plan: PointerEffectPlan, completionPolicy: PointerEffectCompletionPolicy = .endSession
    ) throws -> PointerEffectAcknowledgement {
        let generations = nextGenerations()
        let request = PointerEffectRequest(
            effectID: "effect-\(steps)", session: token, generations: generations, plan: plan,
            completionPolicy: completionPolicy)
        guard kernel.armPointerEffect(request) else { throw SessionRefused() }
        return try kernel.startPointerEffect(request).first()
    }

    // MARK: Drags

    /// The session's next drag step.
    func request(_ operation: PointerDragOperation) -> PointerDragRequest {
        PointerDragRequest(session: token, generations: nextGenerations(), operation: operation)
    }

    /// Sends a request. The kernel's answers arrive in the collector. The runtime looks at the target first, and
    /// `isWanted` is its own check right before the event.
    func send(
        _ request: PointerDragRequest, held: RuntimeHeldInputAuthorization? = nil,
        look: @escaping @Sendable () -> Bool = { true }, isWanted: @escaping @Sendable () -> Bool = { true }
    ) -> Collector<PointerDragAcknowledgement> {
        let answers = Collector<PointerDragAcknowledgement>()
        let checks = RuntimeSubmissionChecks(heldInput: held, probe: { _, _ in look() }, isCurrent: isWanted)
        kernel.performDrag(request, checks: checks) { answers.append($0) }
        return answers
    }

    /// Performs one drag step, and waits for the kernel's answer.
    func drag(
        _ operation: PointerDragOperation, held: RuntimeHeldInputAuthorization? = nil,
        look: @escaping @Sendable () -> Bool = { true }, isWanted: @escaping @Sendable () -> Bool = { true }
    ) throws -> PointerDragAcknowledgement {
        try send(request(operation), held: held, look: look, isWanted: isWanted).first()
    }

    /// Presses the button, and returns the owner of the drag that now holds it.
    func pickUp(
        _ button: PointerButton = .primary, held: RuntimeHeldInputAuthorization? = nil
    ) throws -> PointerDragOwner {
        try #require(drag(.begin(button: button), held: held).outcome.heldOwner)
    }

    /// The same with the key of the primary button, as in the runtime.
    func pickUp(with key: String) throws -> PointerDragOwner {
        guard let press = kernel.press(key).heldPress, kernel.beginButtonDrag(press, for: token)
        else { throw SessionRefused() }
        return try pickUp()
    }

    /// Waits for the releases that are due. True when the kernel says that every button is up.
    func allButtonsAreUp() -> Bool {
        kernel.drainPointerCleanupForTests()
        return kernel.pointerReleaseDebtIsSettled
    }
}

extension PointerDragOutcome {
    var heldOwner: PointerDragOwner? {
        if case .held(let owner) = self { owner } else { nil }
    }
}
