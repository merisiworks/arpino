/// Opaque host generations, never process names, window titles or AX content.
/// The future bridge must advance these on every corresponding change. Session
/// identity must not be reused when replacing an engine instance.
public struct ModalContext: Equatable, Sendable {
    public let session, statusUI, display, desktop, process, focusedContext: UInt64
    public let capability, configuration, presentationOwner: UInt64

    public init(session: UInt64, statusUI: UInt64, display: UInt64, desktop: UInt64,
                process: UInt64, focusedContext: UInt64, capability: UInt64,
                configuration: UInt64, presentationOwner: UInt64) {
        self.session = session; self.statusUI = statusUI; self.display = display
        self.desktop = desktop; self.process = process; self.focusedContext = focusedContext
        self.capability = capability; self.configuration = configuration
        self.presentationOwner = presentationOwner
    }
}

public enum ModalCapability: Equatable, Sendable {
    case available, semanticUnavailable, secureInput
}

public struct ModalEnvironment: Equatable, Sendable {
    public let context: ModalContext
    public let bounds: DesktopRect
    public let capability: ModalCapability

    public init(context: ModalContext, bounds: DesktopRect, capability: ModalCapability) {
        self.context = context; self.bounds = bounds; self.capability = capability
    }
}

/// Explicit engineering bounds supplied by the future host; no timer is owned
/// by this module. Equality with a deadline is expired. Experimental consent
/// is disabled unless the caller explicitly enables it for this frozen policy.
public struct ModalInteractionPolicy: Equatable, Sendable {
    public let requestLifetime, revalidationLifetime, actionLifetime: UInt64
    public let alphabet: QuickModeAlphabet
    public let confirmationKey: String
    public let allowsExperimentalConsent: Bool
    public let continuesGrid: Bool

    public init?(requestLifetime: UInt64, revalidationLifetime: UInt64,
                 actionLifetime: UInt64, alphabet: QuickModeAlphabet = .macOSDefault,
                 confirmationKey: String = "Space", allowsExperimentalConsent: Bool = false,
                 continuesGrid: Bool = false) {
        guard (1...30_000_000_000).contains(requestLifetime),
              (1...1_000_000_000).contains(revalidationLifetime),
              (1...100_000_000).contains(actionLifetime),
              revalidationLifetime <= requestLifetime, actionLifetime <= revalidationLifetime,
              alphabet.keys.count <= 16,
              InOverlayActionBindings.supportedPhysicalKeys.contains(confirmationKey),
              InOverlayActionBindings.reservedKeys[confirmationKey] == nil,
              !alphabet.keys.contains(where: { $0.token == confirmationKey }) else { return nil }
        self.requestLifetime = requestLifetime; self.revalidationLifetime = revalidationLifetime
        self.actionLifetime = actionLifetime; self.alphabet = alphabet
        self.confirmationKey = confirmationKey
        self.allowsExperimentalConsent = allowsExperimentalConsent; self.continuesGrid = continuesGrid
    }
}

public enum ModalConfidence: Equatable, Sendable { case semanticDefault, semanticAction }
public enum ModalSensitivity: Equatable, Sendable {
    /// Native purpose is unknown; presentation must show a generic review warning.
    case unclassified
    case ordinary, systemPermission, security, systemConfiguration, destructiveAction
}

/// Only semantic candidates are admitted. The existing scanner token and
/// geometry types are reused; there is no visual-suggestion identity here.
/// Discovery must establish an enabled eligible action before constructing a
/// candidate. Revalidation must independently repeat that check.
public struct ModalCandidate: Equatable, Sendable {
    public let target: TargetCandidate
    public let actionPoint: DesktopPoint
    public let confidence: ModalConfidence
    public let sensitivity: ModalSensitivity
    public let experimentalConsent: Bool

    public init(target: TargetCandidate, actionPoint: DesktopPoint,
                confidence: ModalConfidence, sensitivity: ModalSensitivity = .ordinary,
                experimentalConsent: Bool = false) {
        self.target = target; self.actionPoint = actionPoint; self.confidence = confidence
        self.sensitivity = sensitivity; self.experimentalConsent = experimentalConsent
    }
}

public struct ModalRequestStamp: Equatable, Sendable {
    public let generation: UInt64
    public let context: ModalContext
}

public struct ModalScanRequest: Equatable, Sendable {
    public let stamp: ModalRequestStamp
    public let bounds: DesktopRect
    public let deadline: UInt64
    public let maximumCandidates: Int
    public let allowsExperimentalConsent: Bool
}

public struct ModalChoice: Equatable, Sendable {
    /// Validated, unique matrix key; never a discovered control label.
    public let label: QuickModeKey
    public let candidate: ModalCandidate
}

public struct ModalPreviewRequest: Equatable, Sendable {
    public let stamp: ModalRequestStamp
    public let revision: UInt64
    public let choices: [ModalChoice]
    /// Nil for every ambiguous catalog, even one containing a default action.
    public let selected: TargetCandidateToken?
}

public enum ModalInputAdmission: Equatable, Sendable { case notReady, choosing, armed }
/// Capture alongside the kernel-admitted input observation, before any queue
/// hop. A fence captured before visible acknowledgement cannot confirm later.
public struct ModalInputFence: Equatable, Sendable {
    public let stamp: ModalRequestStamp
    public let previewRevision: UInt64
    public let admission: ModalInputAdmission
}

public struct ModalRevalidationRequest: Equatable, Sendable {
    public let preview: ModalPreviewRequest
    public let candidate: ModalCandidate
    public let deadline: UInt64
}

/// Inert data, not a PointerEffectRequest, lease, effect ID or posting proof.
/// The future bridge must consume it once through the engine, then apply the
/// existing runtime/kernel gates and immediate native submission recheck.
public struct ModalPrimaryActionIntent: Equatable, Sendable {
    public let validation: ModalRevalidationRequest
    public let deadline: UInt64
}

public enum ModalRejection: Equatable, Sendable {
    case invalidCandidates, incompleteScan, experimentalDisabled, presentationRejected
    case disabled, hitTestFailed, revalidationFailed, expired, invalidTime
    case generationExhausted, actionUnconfirmed
}

/// Safe diagnostics: no associated raw text, candidate, token or geometry.
public enum ModalFailure: Equatable, Sendable {
    case noDialog, noSafeAction, semanticUnavailable, secureInput, timedOut, stale
    case confirmationRejected(ModalRejection)
}

public enum ModalScanOutcome: Equatable, Sendable {
    /// Must represent complete traversal, not a truncated subset. Any overflow
    /// or incomplete scan is rejected rather than dropping candidates.
    case candidates([ModalCandidate])
    case noDialog, noSafeAction, unavailable, secureInput, timedOut, stale, incomplete
}

public enum ModalRevalidationOutcome: Equatable, Sendable {
    /// Enabled state and semantic identity were rechecked; the hit test must
    /// name the exact same candidate and the complete candidate must be stable.
    case valid(candidate: ModalCandidate, hitTest: TargetCandidateToken)
    case changed, unavailable, secureInput, timedOut
    case rejected(ModalRejection)
}

public enum ModalActionAcknowledgement: Equatable, Sendable {
    case committed, rejected, unconfirmed
}

public enum ModalPhase: Equatable, Sendable {
    case idle, scanning, ambiguity, candidatePresented, confirmationArmed
    case revalidating, validated, awaitingCommit, cancelled, complete
    case failed(ModalFailure)
}

public enum ModalDestination: Equatable, Sendable {
    case freshGrid, partialReady, locked, paused, inactive
}

public enum ModalCancellation: Equatable, Sendable { case escape, grid, pause, recovery }

public enum ModalInteractionRequest: Equatable, Sendable {
    case scan(ModalScanRequest)
    case preview(ModalPreviewRequest)
    case revalidate(ModalRevalidationRequest)
    /// Validation finished, but a current-context consume is still required.
    case actionReady(ModalPrimaryActionIntent)
    case primaryAction(ModalPrimaryActionIntent)
    /// Retire native discovery/preview/action work for exactly this request.
    case retire(ModalRequestStamp)
    case end(ModalDestination)
}

public struct ModalDiagnostics: Equatable, Sendable {
    public let phase: ModalPhase
    public let candidateCount: UInt8
    public let scanPercent: UInt8
}
