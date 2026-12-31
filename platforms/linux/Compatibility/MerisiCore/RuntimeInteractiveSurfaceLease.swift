import Foundation

/// Opaque authority held while an interactive settings surface owns keyboard
/// focus. The runtime is the only authority that can create or consume it.
public struct RuntimeInteractiveSettingsLease: Equatable, Sendable {
    fileprivate let safetyGeneration: UInt64
    fileprivate let identifier: UUID

    init(safetyGeneration: UInt64, identifier: UUID) {
        self.safetyGeneration = safetyGeneration
        self.identifier = identifier
    }

    func matches(safetyGeneration: UInt64) -> Bool {
        self.safetyGeneration == safetyGeneration
    }
}

public enum RuntimeInteractiveSettingsLeaseResult: Equatable, Sendable {
    case acquired(RuntimeInteractiveSettingsLease)
    case alreadyHeld(RuntimeInteractiveSettingsLease)
    case rejected(RuntimeInteractiveSettingsLeaseRejection)
}

public enum RuntimeInteractiveSettingsLeaseRejection: Equatable, Sendable {
    case stopped
    case unavailable
    case quitting
    case cleanupUncertain
}

public enum RuntimeInteractiveSettingsLeaseReleaseResult:
    Equatable,
    Sendable
{
    case released(RuntimePhase)
    case ignored(RuntimeInteractiveSettingsLeaseReleaseRejection)
}

public enum RuntimeInteractiveSettingsLeaseReleaseRejection:
    Equatable,
    Sendable
{
    case stale
    case terminal
}

/// Closed result from the kernel-owned fail-open cleanup that precedes settings
/// focus. A caller must not focus the settings surface for the uncertain case.
public enum SafetyKernelInteractiveSettingsPreparationResult:
    Equatable,
    Sendable
{
    case safeToProceed
    case cleanupUncertain
}
