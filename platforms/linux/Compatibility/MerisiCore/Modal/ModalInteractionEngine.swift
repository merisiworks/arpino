/// A serialized, pure reducer for the locked modal preview/confirm contract.
/// The host supplies monotonic time, verified environment snapshots and actual
/// presentation/revalidation/commit receipts. It must route every context or
/// input-custody interruption here and retire requested work. This value owns
/// no input suppression, native handle, clock, callback or pointer effect.
public struct ModalInteractionEngine: Sendable {
    public let policy: ModalInteractionPolicy
    public private(set) var phase: ModalPhase = .idle
    public private(set) var scan: ModalScanRequest?
    public private(set) var preview: ModalPreviewRequest?
    public private(set) var validation: ModalRevalidationRequest?
    public private(set) var action: ModalPrimaryActionIntent?
    public private(set) var confirmationHeld = false
    private var origin: ModalInputFence?
    private var environment: ModalEnvironment?
    private var generation: UInt64
    private var previewRevision: UInt64 = 0
    private var previewVisible = false
    private var lastTime: UInt64 = 0
    private var scanPercent: UInt8 = 0

    public init(policy: ModalInteractionPolicy, previousRequestGeneration: UInt64 = 0) {
        self.policy = policy; generation = previousRequestGeneration
    }

    public var diagnostics: ModalDiagnostics {
        ModalDiagnostics(phase: phase, candidateCount: UInt8(preview?.choices.count ?? 0),
                         scanPercent: scanPercent)
    }

    public var inputFence: ModalInputFence? {
        guard let scan else { return nil }
        let admission: ModalInputAdmission = phase == .confirmationArmed ? .armed
            : (phase == .ambiguity && previewVisible ? .choosing : .notReady)
        return ModalInputFence(stamp: scan.stamp, previewRevision: previewRevision, admission: admission)
    }

    /// An explicit targeting request. The caller supplies whether confirmation
    /// was already held at entry; missing an earlier down cannot become a tap.
    public mutating func start(environment: ModalEnvironment, now: UInt64,
                               confirmationKeyHeld: Bool) -> [ModalInteractionRequest] {
        let retired = retire()
        // A prohibited scan needs its capability destination even when its
        // geometry, time or generation cannot form a valid scan request.
        switch environment.capability {
        case .secureInput:
            phase = .failed(.secureInput); return retired + [.end(.locked)]
        case .semanticUnavailable:
            phase = .failed(.semanticUnavailable); return retired + [.end(.partialReady)]
        case .available: break
        }
        guard generation < .max else {
            phase = .failed(.confirmationRejected(.generationExhausted))
            return retired + [.end(.inactive)]
        }
        generation += 1
        guard environment.bounds.isFiniteAndPositive,
              let deadline = adding(policy.requestLifetime, to: now) else {
            phase = .failed(.confirmationRejected(.invalidCandidates))
            return retired + [.end(.freshGrid)]
        }
        self.environment = environment; lastTime = now
        confirmationHeld = confirmationKeyHeld
        let request = ModalScanRequest(stamp: .init(generation: generation, context: environment.context),
                                       bounds: environment.bounds, deadline: deadline,
                                       maximumCandidates: policy.alphabet.keys.count,
                                       allowsExperimentalConsent: policy.allowsExperimentalConsent)
        scan = request; phase = .scanning
        return retired + [.scan(request)]
    }

    /// Retry/Refresh never revives a token. Capability recheck must have
    /// completed outside this module before a new available snapshot is given.
    public mutating func retry(environment: ModalEnvironment, now: UInt64,
                               confirmationKeyHeld: Bool) -> [ModalInteractionRequest] {
        guard case .failed(let failure) = phase, failure != .secureInput else { return [] }
        return start(environment: environment, now: now, confirmationKeyHeld: confirmationKeyHeld)
    }

    public mutating func updateScanProgress(_ percent: UInt8, stamp: ModalRequestStamp,
                                           environment: ModalEnvironment, now: UInt64) -> [ModalInteractionRequest] {
        guard scan?.stamp == stamp, phase == .scanning else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        if percent <= 100, percent >= scanPercent { scanPercent = percent }
        return []
    }

    public mutating func scanned(_ outcome: ModalScanOutcome, stamp: ModalRequestStamp,
                                 environment: ModalEnvironment, now: UInt64) -> [ModalInteractionRequest] {
        guard scan?.stamp == stamp, phase == .scanning else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        switch outcome {
        case .noDialog: return fail(.noDialog)
        case .noSafeAction: return fail(.noSafeAction)
        case .unavailable: return fail(.semanticUnavailable)
        case .secureInput: return fail(.secureInput)
        case .timedOut: return fail(.timedOut)
        case .stale: return fail(.stale)
        case .incomplete: return fail(.confirmationRejected(.incompleteScan))
        case .candidates(let candidates):
            guard !candidates.isEmpty else { return fail(.noSafeAction) }
            guard candidates.count <= policy.alphabet.keys.count,
                  Set(candidates.map { $0.target.token }).count == candidates.count,
                  candidates.allSatisfy({ valid($0, stamp: stamp, bounds: environment.bounds) })
            else { return fail(.confirmationRejected(.invalidCandidates)) }
            guard policy.allowsExperimentalConsent || !candidates.contains(where: \.experimentalConsent)
            else { return fail(.confirmationRejected(.experimentalDisabled)) }
            let ordered = candidates.sorted { $0.target.token.ordinal < $1.target.token.ordinal }
            let choices = zip(policy.alphabet.keys, ordered).map { ModalChoice(label: $0.0, candidate: $0.1) }
            return present(choices, selected: choices.count == 1 ? choices[0].candidate.target.token : nil)
        }
    }

    public mutating func acknowledgePreview(_ receipt: ModalPreviewRequest, visible: Bool,
                                            environment: ModalEnvironment, now: UInt64) -> [ModalInteractionRequest] {
        guard preview == receipt, !previewVisible,
              phase == .ambiguity || phase == .candidatePresented else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        guard visible else { return fail(.confirmationRejected(.presentationRejected)) }
        previewVisible = true
        if receipt.selected != nil { phase = .confirmationArmed }
        return []
    }

    /// Only already-admitted, unmodified semantic input belongs here. Modifier
    /// changes, lost key custody and other interruptions must call cancel.
    public mutating func key(_ physicalKey: String, phase keyPhase: InputPhase, repeated: Bool,
                             fence: ModalInputFence, environment: ModalEnvironment,
                             now: UInt64) -> [ModalInteractionRequest] {
        guard scan?.stamp == fence.stamp else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        if physicalKey == "Escape", keyPhase == .down { return cancel(.escape) }
        if physicalKey == policy.confirmationKey {
            let wasHeld = confirmationHeld
            confirmationHeld = keyPhase == .down
            if keyPhase == .down {
                origin = !wasHeld && !repeated && fence == inputFence && fence.admission == .armed
                    ? fence : nil
                return []
            }
            let accepted = wasHeld && !repeated && origin == fence && fence == inputFence
                && fence.admission == .armed && self.phase == .confirmationArmed
            origin = nil
            guard accepted, let preview, let candidate = selectedCandidate,
                  let end = adding(policy.revalidationLifetime, to: now), let scan else { return [] }
            let request = ModalRevalidationRequest(preview: preview, candidate: candidate,
                                                   deadline: min(end, scan.deadline))
            validation = request; self.phase = .revalidating
            return [.revalidate(request)]
        }
        origin = nil
        if physicalKey == "Delete" {
            // Backspace returns a selection to its original catalog: same scan,
            // deadline and choices. A fresh revision voids the old preview's
            // acknowledgements and fences; held confirmation stays held.
            // In-flight revalidation/action work is never retracted here.
            guard keyPhase == .down, !repeated, fence.previewRevision == previewRevision,
                  self.phase == .candidatePresented || self.phase == .confirmationArmed,
                  let preview, preview.selected != nil else { return [] }
            return present(preview.choices, selected: nil)
        }
        guard keyPhase == .down, !repeated, fence == inputFence, fence.admission == .choosing,
              let preview, let choice = preview.choices.first(where: { $0.label.token == physicalKey })
        else { return [] }
        return present(preview.choices, selected: choice.candidate.target.token)
    }

    public mutating func revalidated(_ outcome: ModalRevalidationOutcome,
                                     request: ModalRevalidationRequest,
                                     environment: ModalEnvironment, now: UInt64) -> [ModalInteractionRequest] {
        guard validation == request, phase == .revalidating else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        switch outcome {
        case .changed: return fail(.stale)
        case .unavailable: return fail(.semanticUnavailable)
        case .secureInput: return fail(.secureInput)
        case .timedOut: return fail(.timedOut)
        case .rejected(let reason): return fail(.confirmationRejected(reason))
        case .valid(let candidate, let hitTest):
            guard candidate == request.candidate else { return fail(.stale) }
            guard hitTest == candidate.target.token else { return fail(.confirmationRejected(.hitTestFailed)) }
            guard let end = adding(policy.actionLifetime, to: now), let scan else {
                return fail(.confirmationRejected(.expired))
            }
            let intent = ModalPrimaryActionIntent(validation: request, deadline: min(end, scan.deadline))
            action = intent; phase = .validated
            return [.actionReady(intent)]
        }
    }

    /// A single-use handoff, still inert. The future host must serialize this
    /// check with its native submission gate; retaining an emitted value does
    /// not authorize posting after cancellation, expiry or context change.
    public mutating func consumeAction(_ intent: ModalPrimaryActionIntent,
                                      environment: ModalEnvironment, now: UInt64) -> [ModalInteractionRequest] {
        guard action == intent, phase == .validated else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        phase = .awaitingCommit
        return [.primaryAction(intent)]
    }

    public mutating func acknowledgeAction(_ intent: ModalPrimaryActionIntent,
                                          result: ModalActionAcknowledgement,
                                          environment: ModalEnvironment, now: UInt64) -> [ModalInteractionRequest] {
        guard action == intent, phase == .awaitingCommit else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        guard result == .committed else { return fail(.confirmationRejected(.actionUnconfirmed)) }
        let requests = retire(); phase = .complete
        return requests + [.end(policy.continuesGrid ? .freshGrid : .inactive)]
    }

    public mutating func observe(environment: ModalEnvironment, now: UInt64) -> [ModalInteractionRequest] {
        guard scan != nil else { return [] }
        if let failure = check(environment, now: now) { return fail(failure) }
        return []
    }

    public mutating func cancel(_ reason: ModalCancellation) -> [ModalInteractionRequest] {
        let wasLocked = phase == .failed(.secureInput)
        if scan == nil {
            guard case .failed = phase else { return [] }
        }
        let requests = retire(); phase = .cancelled
        let destination: ModalDestination = switch reason {
        case .escape, .grid: wasLocked ? .locked : .freshGrid
        case .pause: .paused
        case .recovery: .inactive
        }
        return requests + [.end(destination)]
    }

    private var selectedCandidate: ModalCandidate? {
        guard let preview, let selected = preview.selected else { return nil }
        return preview.choices.first { $0.candidate.target.token == selected }?.candidate
    }

    private mutating func present(_ choices: [ModalChoice], selected: TargetCandidateToken?) -> [ModalInteractionRequest] {
        guard let scan, previewRevision < .max else { return fail(.confirmationRejected(.generationExhausted)) }
        previewRevision += 1; previewVisible = false; origin = nil
        let request = ModalPreviewRequest(stamp: scan.stamp, revision: previewRevision,
                                          choices: choices, selected: selected)
        preview = request; phase = selected == nil ? .ambiguity : .candidatePresented
        return [.preview(request)]
    }

    private mutating func check(_ current: ModalEnvironment, now: UInt64) -> ModalFailure? {
        if current.capability == .secureInput { return .secureInput }
        if current.capability == .semanticUnavailable { return .semanticUnavailable }
        guard current == environment else { return .stale }
        guard now >= lastTime else { return .confirmationRejected(.invalidTime) }
        lastTime = now
        guard let scan, now < scan.deadline else { return .timedOut }
        if phase == .revalidating, let validation, now >= validation.deadline {
            return .confirmationRejected(.expired)
        }
        if let action, now >= action.deadline { return .confirmationRejected(.expired) }
        return nil
    }

    private func valid(_ candidate: ModalCandidate, stamp: ModalRequestStamp, bounds: DesktopRect) -> Bool {
        let frame = candidate.target.frame, point = candidate.actionPoint
        return candidate.target.token.requestGeneration == stamp.generation
            && frame.isFiniteAndPositive && bounds.intersection(frame) == frame
            && point.isFinite && point.x == point.x.rounded() && point.y == point.y.rounded()
            && frame.contains(point) && bounds.contains(point)
    }

    private mutating func fail(_ reason: ModalFailure) -> [ModalInteractionRequest] {
        let requests = retire(); phase = .failed(reason)
        let destination: ModalDestination = switch reason {
        case .secureInput: .locked
        case .semanticUnavailable: .partialReady
        default: .freshGrid
        }
        return requests + [.end(destination)]
    }

    private mutating func retire() -> [ModalInteractionRequest] {
        let old = scan?.stamp
        scan = nil; preview = nil; validation = nil; action = nil; environment = nil
        origin = nil; confirmationHeld = false; previewVisible = false
        previewRevision = 0; scanPercent = 0
        return old.map { [.retire($0)] } ?? []
    }

    private func adding(_ duration: UInt64, to now: UInt64) -> UInt64? {
        let (end, overflow) = now.addingReportingOverflow(duration)
        return overflow ? nil : end
    }
}
