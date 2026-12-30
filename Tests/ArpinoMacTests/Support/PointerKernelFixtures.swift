@preconcurrency import CoreGraphics
import Foundation
import Testing
@testable import ArpinoCore
@testable import ArpinoMac

// The safety kernel on top of the pointer output: a session is opened, and clicks and drags are asked for, in the way
// the app's runtime does it.

/// A kernel with an open session and one pointer action that is ready to go.
struct ArmedPointerEffect {
    let kernel: SafetyKernel
    let request: PointerEffectRequest

    init(output: MacPointerEffectOutput,
         plan: PointerEffectPlan = .moveAndClick(target: nativePointerTarget), placeIsChecked: Bool = false,
         clock: Locked<UInt64> = Locked(100),
         hasPermission: @escaping @Sendable () -> Bool = { true }) throws {
        kernel = SafetyKernel(
            monotonicNowNanoseconds: { clock.value }, pointerEffectOutput: output, hasPermission: hasPermission)
        kernel.start()
        kernel.setKeyMap(.testing())
        request = PointerEffectRequest(effectID: "armed-effect", session: try kernel.open(.grid),
                                       generations: pointerGenerations(request: 1), plan: plan,
                                       placeIsChecked: placeIsChecked)
        guard kernel.armPointerEffect(request) else { throw SessionRefused() }
    }

    func start(isWanted: @escaping @Sendable () -> Bool = { true }) -> Collector<PointerEffectAcknowledgement> {
        kernel.startPointerEffect(request, isWanted: isWanted)
    }

    /// The answer about an action that was broken off after so many presses, and whose button is up again.
    func brokenOffAndCleaned(presses: Int = 1) -> PointerEffectAcknowledgement { .failed(request, presses: presses) }

    /// Performs the action, and waits for the kernel's answer.
    func perform(isWanted: @escaping @Sendable () -> Bool = { true }) throws -> PointerEffectAcknowledgement {
        try start(isWanted: isWanted).first()
    }
}

/// The app's output, with a count of how often the kernel asks it to let a drag go.
final class RecoveryCountingOutput: PointerEffectOutput {
    private let output: MacPointerEffectOutput
    let recoveryCalls = Locked(0)
    init(_ output: MacPointerEffectOutput) { self.output = output }

    func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult {
        recoveryCalls.increment()
        return output.releaseDragForRecovery(owner: owner)
    }

    var isAvailable: Bool { output.isAvailable }
    func begin(_ request: PointerEffectRequest) -> PointerEffectPreparationResult { output.begin(request) }
    func finish(effectID: String) { output.finish(effectID: effectID) }
    func post(_ primitive: PointerEffectPrimitive, submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
              submissionIsCurrent: @escaping @Sendable () -> Bool,
              didSubmit: @escaping @Sendable (DesktopPoint?) -> Void) -> PointerPrimitiveOutputResult {
        output.post(primitive, submissionProbe: submissionProbe, submissionIsCurrent: submissionIsCurrent,
                    didSubmit: didSubmit)
    }
    func releaseForRecovery(_ button: PointerButton,
                            expectedOwner: PointerEffectRequest) -> PointerPrimitiveOutputResult {
        output.releaseForRecovery(button, expectedOwner: expectedOwner)
    }
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner, from start: DesktopPoint?,
                  submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  holdIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult {
        output.postDrag(primitive, owner: owner, from: start, submissionProbe: submissionProbe,
                        submissionIsCurrent: submissionIsCurrent, holdIsCurrent: holdIsCurrent, didSubmit: didSubmit)
    }
}

/// A drag session on the app's output. Only macOS is a stand-in.
final class DragSession: KernelSession, @unchecked Sendable {
    let mouse: FakeMouse
    let output: MacPointerEffectOutput
    /// What the output may do.
    let authority: Locked<MacPointerOutputAuthority>
    private let whenAuthorityIsRead: Hook
    /// What a direct read of the keyboard finds held.
    let heldKeys = Locked<Set<String>>([])
    /// The latest press of each key that holds or moves something.
    private let presses = Locked<[String: HeldPress]>([:])

    init(keyMap: KeyMap = .testing(), freeMode: Bool = true, clock: Locked<UInt64> = Locked(1_000_000)) throws {
        let mouse = FakeMouse(), hook = Hook(), authority = Locked(readyPointerAuthority)
        self.mouse = mouse
        self.authority = authority
        whenAuthorityIsRead = hook
        output = pointerOutput(mouse, authority: {
            hook.pass()
            return authority.value
        })
        try super.init(kernel: SafetyKernel(
            monotonicNowNanoseconds: { clock.value }, pointerEffectOutput: output, hasPermission: { true }),
            keyMap: keyMap, freeMode: freeMode, clock: clock)
        kernel.setKeyStateProbe { [heldKeys] in heldKeys.value.contains($0) }
    }

    /// The person presses a key or lets it go.
    @discardableResult
    func key(_ name: String, _ phase: KeyPhase = .down) -> KeyDecision {
        if phase == .down { heldKeys.update { _ = $0.insert(name) } } else { releaseUnseen(name) }
        let decision = kernel.observeInput(KeyEvent(physicalKey: name, phase: phase))
        if let press = decision.heldPress { presses.update { $0[name] = press } }
        return decision
    }

    /// The person lets a key go, and its event never arrives.
    func releaseUnseen(_ name: String) { heldKeys.update { _ = $0.remove(name) } }

    /// Runs `action` during the last checks of the next step: right before the held keys are asked whether they permit
    /// it, or right after that. The output reads what it may do at both moments.
    func duringTheLastChecks(afterTheKeys: Bool = false, _ action: @escaping @Sendable () -> Void) {
        mouse.duringQuestion.once { [whenAuthorityIsRead] in
            whenAuthorityIsRead.once(atPass: afterTheKeys ? 2 : 1, action)
        }
    }

    /// The person moves the mouse, and the kernel hears of it.
    func movePhysicalMouse(to point: DesktopPoint = DesktopPoint(x: 24, y: 36)) {
        mouse.pointer = point
        kernel.mouseWasMoved()
    }

    /// What the runtime passes along with a step that the latest press of this button key asks for.
    func holding(
        _ buttonKey: String, mayBeUp: Bool, moving directions: Set<Direction> = []
    ) throws -> RuntimeHeldInputAuthorization {
        guard let press = presses.value[buttonKey] else { throw SessionRefused() }
        return try holding(.buttonKey(press, mayBeUp: mayBeUp), moving: directions)
    }

    /// What the runtime passes along with a step that depends on held keys.
    func holding(
        _ owner: HeldOwnerQuery, moving directions: Set<Direction> = []
    ) throws -> RuntimeHeldInputAuthorization {
        guard case .authorized(let held) = kernel.heldInputAuthorization(
            for: token, owner: owner, motion: HeldContributions(directions: directions)) else { throw SessionRefused() }
        return held
    }
}
