import Foundation
@testable import ArpinoCore

/// What a person does at the keyboard, for tests of the safety kernel alone. The answer says who gets the key and what
/// it means.
extension SafetyKernel {
    @discardableResult
    func press(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyDecision {
        observeInput(.down(key, modifiers))
    }

    @discardableResult
    func release(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyDecision {
        observeInput(.up(key, modifiers))
    }

    /// The key stays down, and macOS repeats its press.
    @discardableResult
    func keepHolding(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyDecision {
        observeInput(.repeated(key, modifiers))
    }

    func tap(_ keys: String...) {
        for key in keys { press(key); release(key) }
    }
}

extension SafetyKernel {
    /// A kernel with these settings and nothing open. It posts nothing, and its clock stands still.
    static func ready(_ settings: RuntimeSettings = .testing) -> SafetyKernel {
        let kernel = withoutOutput()
        kernel.start()
        kernel.setKeyMap(.testing(settings: settings))
        return kernel
    }

    /// The same kernel with an open mode.
    static func withOpen(_ mode: SessionMode, _ settings: RuntimeSettings = .testing) throws -> SafetyKernel {
        let kernel = ready(settings)
        try kernel.open(mode)
        return kernel
    }
}

extension KeyIntent {
    /// The press of the click key that this is about, if it is about one.
    var clickKey: ClickKeyPress? {
        switch self {
        case .clickKeyPressed(let press), .clickKeyReleased(let press): press
        default: nil
        }
    }

    var dragKey: DragKeyPress? {
        switch self {
        case .dragKeyPressed(let press), .dragKeyReleased(let press): press
        default: nil
        }
    }
}

extension KernelSession {
    /// The same on a pointer of the test, in the grid or in Free Mode.
    convenience init(
        output: any PointerEffectOutput, freeMode: Bool, settings: RuntimeSettings = .testing,
        clock: Locked<UInt64> = Locked(100), hasPermission: @escaping @Sendable () -> Bool = { true }
    ) throws {
        try self.init(
            kernel: SafetyKernel(
                monotonicNowNanoseconds: { clock.value }, pointerEffectOutput: output, hasPermission: hasPermission),
            keyMap: .testing(settings: settings), freeMode: freeMode, clock: clock)
    }
}
