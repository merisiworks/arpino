import Foundation

/// The lifecycle of the pure progress-store reducer. It grants no storage authority.
public enum PracticeProgressStoreLifecycle: Sendable, Equatable {
    case running
    case stopping
    case terminal
}

public enum PracticeProgressStoreReadiness: Sendable, Equatable {
    case unloaded
    case usable
    case blocked
}

/// Separates the current load observation from the durable unsupported-source latch.
public enum PracticeProgressStoreSourceStatus: Sendable, Equatable {
    case unloaded
    case available
    case recoverableFailure
    case unsupported
    case recoveryRequired
}

public enum PracticeProgressStoreFailure: Sendable, Equatable {
    case loadMalformed
    case loadUnsafe
    case loadUnreadable
    case unsupportedSource
    case saveFailed
    case resetFailed
    case writeSourceConflict
    case writeSourceMalformed
    case writeSourceUnsafe
    case writeSourceUnreadable
    case recoveryRequired
    case publicationIndeterminate
    case unsavedAtShutdown
    case counterExhausted
}

public enum PracticeProgressStoreOperationKind: Sendable, Equatable {
    case load
    case save
    case reset
}

/// Correlation metadata intentionally excludes storage bytes and locations.
public struct PracticeProgressStoreOperation: Sendable, Equatable {
    public let kind: PracticeProgressStoreOperationKind
    public let id: UInt64

    public init(kind: PracticeProgressStoreOperationKind, id: UInt64) {
        self.kind = kind
        self.id = id
    }
}

/// A value for the later serial storage adapter to perform.
public enum PracticeProgressStoreEffect: Sendable, Equatable {
    case load(id: UInt64)
    case save(id: UInt64, expectedSource: PracticeProgressDurableSource, bytes: Data)
    case reset(id: UInt64, bytes: Data)

    public var id: UInt64 {
        switch self {
        case let .load(id), let .save(id, _, _), let .reset(id, _): id
        }
    }

    public var kind: PracticeProgressStoreOperationKind {
        switch self {
        case .load: .load
        case .save: .save
        case .reset: .reset
        }
    }
}

/// Adapter assertions. Trusted bytes are decoded immediately and never retained by state.
public enum PracticeProgressStoreLoadOutcome: Sendable, Equatable {
    case trustedMissing
    case trustedBytes(Data)
    case unsafeSource
    case unreadableSource
}

/// The last source observation that has been confirmed durable by the store.
public enum PracticeProgressDurableSource: Sendable, Equatable {
    case missing
    case present(PracticeProgress)
}

public enum PracticeProgressStoreWriteFailure: Sendable, Equatable {
    case ioFailure
    case sourceConflict
    case unsupportedSource
    case malformedSource
    case unsafeSource
    case unreadableSource
    case recoveryArtifactsOccupied
}

public enum PracticeProgressStoreWriteOutcome: Sendable, Equatable {
    case committed
    case notPublished(PracticeProgressStoreWriteFailure)
    case publicationIndeterminate
}

public enum PracticeProgressStoreResult: Sendable, Equatable {
    case load(id: UInt64, outcome: PracticeProgressStoreLoadOutcome)
    case save(id: UInt64, outcome: PracticeProgressStoreWriteOutcome)
    case reset(id: UInt64, outcome: PracticeProgressStoreWriteOutcome)

    var operation: PracticeProgressStoreOperation {
        switch self {
        case let .load(id, _): PracticeProgressStoreOperation(kind: .load, id: id)
        case let .save(id, _): PracticeProgressStoreOperation(kind: .save, id: id)
        case let .reset(id, _): PracticeProgressStoreOperation(kind: .reset, id: id)
        }
    }
}

public enum PracticeProgressStoreDisposition: Sendable, Equatable {
    case accepted
    case neutral
    case notReady
    case sourceBlocked
    case dirty
    case staleEpoch
    case unsupportedCandidate
    case operationMismatch
    case busy
    case stopping
    case terminal
    case counterExhausted
}

public struct PracticeProgressStoreSnapshot: Sendable, Equatable {
    public let progress: PracticeProgress
    public let lifecycle: PracticeProgressStoreLifecycle
    public let readiness: PracticeProgressStoreReadiness
    public let sourceStatus: PracticeProgressStoreSourceStatus
    public let writeInhibited: Bool
    public let epoch: UInt64
    public let unsaved: Bool
    public let failure: PracticeProgressStoreFailure?
    public let pendingEffect: PracticeProgressStoreOperation?
}

public struct PracticeProgressStoreTransition: Sendable, Equatable {
    public let snapshot: PracticeProgressStoreSnapshot
    public let disposition: PracticeProgressStoreDisposition
    public let effect: PracticeProgressStoreEffect?
}

/// Pure aggregate state for a later serial storage owner. It has no file, queue, or callback access.
public struct PracticeProgressStoreState: Sendable {
    public private(set) var snapshot: PracticeProgressStoreSnapshot

    private var progress = PracticeProgress()
    private var baseline: PracticeProgressDurableSource?
    private var lifecycle: PracticeProgressStoreLifecycle = .running
    private var recoverableFailure = false
    private var unsupportedLatch = false
    private var recoveryLatch = false
    private var failure: PracticeProgressStoreFailure?
    private var epoch: UInt64 = 0
    private var lastIssuedOperationID: UInt64 = 0
    private var pending: Pending?

    private struct Pending: Sendable {
        let operation: PracticeProgressStoreOperation
        let capturedAggregate: PracticeProgress?
    }

    public init() {
        snapshot = PracticeProgressStoreSnapshot(
            progress: PracticeProgress(), lifecycle: .running, readiness: .unloaded,
            sourceStatus: .unloaded, writeInhibited: true, epoch: 0, unsaved: false,
            failure: nil, pendingEffect: nil
        )
    }

    /// Narrow test-only counter seam; it cannot replace aggregate state or bypass admissions.
    @_spi(PracticeProgressStoreOwnerTesting)
    public init(testingLastIssuedOperationID: UInt64, testingEpoch: UInt64) {
        lastIssuedOperationID = testingLastIssuedOperationID
        epoch = testingEpoch
        snapshot = PracticeProgressStoreSnapshot(
            progress: PracticeProgress(), lifecycle: .running, readiness: .unloaded,
            sourceStatus: .unloaded, writeInhibited: true, epoch: testingEpoch, unsaved: false,
            failure: nil, pendingEffect: nil
        )
    }

    /// Narrow test-only counter seam; aggregate and admission state stay intact.
    mutating func seedCounters(
        testingLastIssuedOperationID: UInt64,
        testingEpoch: UInt64
    ) {
        lastIssuedOperationID = testingLastIssuedOperationID
        epoch = testingEpoch
        refreshSnapshot()
    }

    public mutating func beginLoad() -> PracticeProgressStoreTransition {
        guard lifecycle == .running else { return transition(lifecycleDisposition) }
        guard pending == nil else { return transition(.busy) }
        guard !isDirty else { return transition(.dirty) }
        guard let allocation = allocateOperation(kind: .load, advancingEpoch: true) else { return transition(.counterExhausted) }
        pending = Pending(operation: allocation, capturedAggregate: nil)
        refreshSnapshot()
        return transition(.accepted, effect: .load(id: allocation.id))
    }

    public mutating func beginSave() -> PracticeProgressStoreTransition {
        guard lifecycle != .terminal else { return transition(.terminal) }
        guard pending == nil else { return transition(.busy) }
        guard let baseline else { return transition(initialSourceDisposition) }
        guard !writeInhibited else { return transition(.sourceBlocked) }
        guard isDirty else { return transition(.neutral) }
        guard let bytes = try? PracticeProgressCodec.encode(progress) else {
            return transition(.unsupportedCandidate)
        }
        guard let allocation = allocateOperation(kind: .save, advancingEpoch: false) else { return transition(.counterExhausted) }
        pending = Pending(operation: allocation, capturedAggregate: progress)
        refreshSnapshot()
        return transition(.accepted, effect: .save(
            id: allocation.id,
            expectedSource: baseline,
            bytes: bytes
        ))
    }

    public mutating func beginReset() -> PracticeProgressStoreTransition {
        guard lifecycle == .running else { return transition(lifecycleDisposition) }
        guard pending == nil else { return transition(.busy) }
        guard let bytes = try? PracticeProgressCodec.encode(PracticeProgress()) else {
            return transition(.unsupportedCandidate)
        }
        guard let allocation = allocateOperation(kind: .reset, advancingEpoch: true) else { return transition(.counterExhausted) }
        pending = Pending(operation: allocation, capturedAggregate: PracticeProgress())
        refreshSnapshot()
        return transition(.accepted, effect: .reset(id: allocation.id, bytes: bytes))
    }

    public mutating func recordGuided(
        _ outcome: PracticeGuidedOutcome,
        lessonID: PracticeLessonID,
        epoch suppliedEpoch: UInt64
    ) -> PracticeProgressStoreTransition {
        if let rejection = mutationRejection(for: suppliedEpoch) { return transition(rejection) }
        return mutate(progress.recordingGuidedOutcome(outcome, for: lessonID))
    }

    public mutating func recordChallenge(
        _ completion: PracticeChallengeCompletion,
        lessonID: PracticeLessonID,
        scoringVersion: Int,
        epoch suppliedEpoch: UInt64
    ) -> PracticeProgressStoreTransition {
        guard let rejection = mutationRejection(for: suppliedEpoch) else {
            guard scoringVersion == 1 else { return transition(.unsupportedCandidate) }
            return mutate(progress.recordingChallengeCompletion(completion, for: lessonID, scoringVersion: scoringVersion))
        }
        return transition(rejection)
    }

    public mutating func settle(_ result: PracticeProgressStoreResult) -> PracticeProgressStoreTransition {
        guard lifecycle != .terminal else { return transition(.terminal) }
        guard let pending, pending.operation == result.operation else { return transition(.operationMismatch) }
        self.pending = nil

        switch result {
        case let .load(_, outcome):
            settleLoad(outcome)
        case let .save(_, outcome):
            settleSave(outcome, pending: pending)
        case let .reset(_, outcome):
            settleReset(outcome)
        }
        refreshSnapshot()
        return transition(.accepted)
    }

    public mutating func stopAdmissions() -> PracticeProgressStoreTransition {
        switch lifecycle {
        case .running:
            lifecycle = .stopping
            refreshSnapshot()
            return transition(.accepted)
        case .stopping, .terminal:
            return transition(.neutral)
        }
    }

    public mutating func finalizeShutdown() -> PracticeProgressStoreTransition {
        guard lifecycle != .terminal else { return transition(.neutral) }
        guard pending == nil else { return transition(.busy) }
        lifecycle = .terminal
        if isDirty, failure == nil { failure = .unsavedAtShutdown }
        refreshSnapshot()
        return transition(.accepted)
    }

    private func mutationRejection(for suppliedEpoch: UInt64) -> PracticeProgressStoreDisposition? {
        guard lifecycle == .running else { return lifecycleDisposition }
        guard suppliedEpoch == epoch else { return .staleEpoch }
        guard baseline != nil else { return initialSourceDisposition }
        guard !writeInhibited else { return .sourceBlocked }
        guard pending?.operation.kind != .load, pending?.operation.kind != .reset else { return .busy }
        return nil
    }

    private mutating func mutate(_ candidate: PracticeProgress) -> PracticeProgressStoreTransition {
        guard candidate != progress else { return transition(.neutral) }
        guard (try? PracticeProgressCodec.encode(candidate)) != nil else { return transition(.unsupportedCandidate) }
        progress = candidate
        refreshSnapshot()
        return transition(.accepted)
    }

    private mutating func settleLoad(_ outcome: PracticeProgressStoreLoadOutcome) {
        switch outcome {
        case .trustedMissing:
            progress = PracticeProgress()
            baseline = .missing
            recoverableFailure = false
            clearLoadFailure()
        case let .trustedBytes(bytes):
            do {
                let decoded = try PracticeProgressCodec.decode(bytes)
                progress = decoded
                baseline = .present(decoded)
                recoverableFailure = false
                clearLoadFailure()
            } catch PracticeProgressCodecError.unsupported {
                unsupportedLatch = true
                failure = .unsupportedSource
            } catch PracticeProgressCodecError.malformed {
                recoverableFailure = true
                failure = .loadMalformed
            } catch {
                recoverableFailure = true
                failure = .loadMalformed
            }
        case .unsafeSource:
            recoverableFailure = true
            failure = .loadUnsafe
        case .unreadableSource:
            recoverableFailure = true
            failure = .loadUnreadable
        }
    }

    private mutating func clearLoadFailure() {
        switch failure {
        case .loadMalformed, .loadUnsafe, .loadUnreadable,
             .writeSourceConflict, .writeSourceMalformed,
             .writeSourceUnsafe, .writeSourceUnreadable:
            failure = nil
        default:
            break
        }
    }

    private mutating func settleSave(
        _ outcome: PracticeProgressStoreWriteOutcome,
        pending: Pending
    ) {
        switch outcome {
        case .committed:
            baseline = pending.capturedAggregate.map(PracticeProgressDurableSource.present)
            if failure == .saveFailed { failure = nil }
        case let .notPublished(failure):
            settleWriteFailure(failure, fallback: .saveFailed)
        case .publicationIndeterminate:
            recoveryLatch = true
            failure = .publicationIndeterminate
        }
    }

    private mutating func settleReset(_ outcome: PracticeProgressStoreWriteOutcome) {
        switch outcome {
        case .committed:
            progress = PracticeProgress()
            baseline = .present(PracticeProgress())
            recoverableFailure = false
            unsupportedLatch = false
            recoveryLatch = false
            failure = nil
        case let .notPublished(failure):
            settleWriteFailure(failure, fallback: .resetFailed)
        case .publicationIndeterminate:
            recoveryLatch = true
            failure = .publicationIndeterminate
        }
    }

    private mutating func settleWriteFailure(
        _ writeFailure: PracticeProgressStoreWriteFailure,
        fallback: PracticeProgressStoreFailure
    ) {
        switch writeFailure {
        case .ioFailure:
            failure = fallback
        case .sourceConflict:
            recoverableFailure = true
            failure = .writeSourceConflict
        case .malformedSource:
            recoverableFailure = true
            failure = .writeSourceMalformed
        case .unsafeSource:
            recoverableFailure = true
            failure = .writeSourceUnsafe
        case .unreadableSource:
            recoverableFailure = true
            failure = .writeSourceUnreadable
        case .unsupportedSource:
            unsupportedLatch = true
            failure = .unsupportedSource
        case .recoveryArtifactsOccupied:
            recoveryLatch = true
            failure = .recoveryRequired
        }
    }

    private mutating func allocateOperation(
        kind: PracticeProgressStoreOperationKind,
        advancingEpoch: Bool
    ) -> PracticeProgressStoreOperation? {
        let idIncrement = lastIssuedOperationID.addingReportingOverflow(1)
        guard !idIncrement.overflow else {
            exhaustCounters()
            return nil
        }
        let nextID = idIncrement.partialValue
        let nextEpoch: UInt64
        if advancingEpoch {
            let epochIncrement = epoch.addingReportingOverflow(1)
            guard !epochIncrement.overflow else {
                exhaustCounters()
                return nil
            }
            nextEpoch = epochIncrement.partialValue
        } else {
            nextEpoch = epoch
        }
        lastIssuedOperationID = nextID
        epoch = nextEpoch
        return PracticeProgressStoreOperation(kind: kind, id: nextID)
    }

    private mutating func exhaustCounters() {
        lifecycle = .terminal
        failure = .counterExhausted
        refreshSnapshot()
    }

    private var lifecycleDisposition: PracticeProgressStoreDisposition {
        lifecycle == .terminal ? .terminal : .stopping
    }

    private var initialSourceDisposition: PracticeProgressStoreDisposition {
        recoverableFailure || unsupportedLatch || recoveryLatch ? .sourceBlocked : .notReady
    }

    private var isDirty: Bool {
        guard let baseline else { return false }
        switch baseline {
        case .missing:
            return progress != PracticeProgress()
        case let .present(value):
            return progress != value
        }
    }

    private var writeInhibited: Bool {
        baseline == nil || recoverableFailure || unsupportedLatch || recoveryLatch
    }

    private var readiness: PracticeProgressStoreReadiness {
        if baseline != nil { return .usable }
        return recoverableFailure || unsupportedLatch || recoveryLatch ? .blocked : .unloaded
    }

    private var sourceStatus: PracticeProgressStoreSourceStatus {
        if recoveryLatch { return .recoveryRequired }
        if unsupportedLatch { return .unsupported }
        if recoverableFailure { return .recoverableFailure }
        return baseline == nil ? .unloaded : .available
    }

    private mutating func refreshSnapshot() {
        snapshot = PracticeProgressStoreSnapshot(
            progress: progress,
            lifecycle: lifecycle,
            readiness: readiness,
            sourceStatus: sourceStatus,
            writeInhibited: writeInhibited,
            epoch: epoch,
            unsaved: isDirty,
            failure: failure,
            pendingEffect: pending?.operation
        )
    }

    private func transition(
        _ disposition: PracticeProgressStoreDisposition,
        effect: PracticeProgressStoreEffect? = nil
    ) -> PracticeProgressStoreTransition {
        PracticeProgressStoreTransition(snapshot: snapshot, disposition: disposition, effect: effect)
    }
}
