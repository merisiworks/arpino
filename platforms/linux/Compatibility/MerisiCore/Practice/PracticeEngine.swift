/// The kind of bounded, simulated practice run.
public enum PracticeMode: Sendable, Equatable {
    case guided
    case challenge
}

public enum PracticeTerminal: Sendable, Equatable {
    case completed
    case skipped
    case aborted
    case interrupted
}

public enum PracticeTargetRequest: Sendable, Equatable {
    case retry(PracticeTarget)
    case next(correctOrdinal: Int)
}

public enum PracticePhase: Sendable, Equatable {
    case active(PracticeTarget)
    case awaitingTarget(PracticeTargetRequest)
    case paused(target: PracticeTarget, pauseLessonCompletionPending: Bool)
    case terminal(PracticeTerminal)
}

public enum PracticeDisposition: Sendable, Equatable {
    case accepted
    case neutral
    case duplicate
    case stale
    case terminal
}

public struct PracticeSnapshot: Sendable, Equatable {
    public let lessonID: PracticeLessonID
    public let mode: PracticeMode
    public let phase: PracticePhase
    public let score: PracticeScoreSnapshot
    public let clock: PracticeClock
    public let progress: PracticeProgress

    public init(
        lessonID: PracticeLessonID,
        mode: PracticeMode,
        phase: PracticePhase,
        score: PracticeScoreSnapshot,
        clock: PracticeClock,
        progress: PracticeProgress
    ) {
        self.lessonID = lessonID
        self.mode = mode
        self.phase = phase
        self.score = score
        self.clock = clock
        self.progress = progress
    }
}

public struct PracticeTransition: Sendable, Equatable {
    public let snapshot: PracticeSnapshot
    public let disposition: PracticeDisposition

    public init(snapshot: PracticeSnapshot, disposition: PracticeDisposition) {
        self.snapshot = snapshot
        self.disposition = disposition
    }
}

/// A pure lifecycle reducer for one simulated lesson. It has no input or effect authority.
public struct PracticeEngine: Sendable {
    public private(set) var snapshot: PracticeSnapshot

    private let lesson: PracticeLesson
    private let seed: UInt64
    private let layout: PracticeTargetLayout
    private let scoringVersion: Int
    private var pendingRequest: PracticeTargetRequest?
    private var controlTarget: PracticeTarget
    private var lastConsumedStamp: PracticeAttemptStamp?
    private var pauseLessonReadyToConfirm = false

    public init?(
        lessonID: PracticeLessonID,
        mode: PracticeMode,
        progress: PracticeProgress,
        modalLessonAvailable: Bool,
        seed: UInt64,
        layout: PracticeTargetLayout,
        firstTarget: PracticeTarget?,
        scoringVersion: Int,
        startedAt: UInt64
    ) {
        guard scoringVersion >= 0,
              let lesson = PracticeLesson.descriptor(for: lessonID),
              lesson.prerequisites.isSubset(of: progress.completedLessonIDs),
              lessonID != .modalPreviewConfirm || modalLessonAvailable,
              mode != .challenge || progress.isChallengeUnlocked(for: lessonID),
              mode != .challenge || !lesson.isRecoveryLesson,
              let firstTarget,
              let expectedFirstTarget = PracticeTargetGenerator.make(
                lessonID: lessonID,
                correctOrdinal: 0,
                seed: seed,
                layout: layout,
                stamp: firstTarget.stamp
              ),
              firstTarget == expectedFirstTarget
        else { return nil }

        var clock = PracticeClock()
        if !lesson.isRecoveryLesson { guard clock.start(at: startedAt) else { return nil } }
        self.lesson = lesson
        self.seed = seed
        self.layout = layout
        self.scoringVersion = scoringVersion
        self.controlTarget = firstTarget
        self.snapshot = PracticeSnapshot(
            lessonID: lessonID,
            mode: mode,
            phase: .active(firstTarget),
            score: PracticeScoreSnapshot(),
            clock: clock,
            progress: progress
        )
    }

    public mutating func resolved(stamp: PracticeAttemptStamp, resolution: PracticeResolution, now: UInt64) -> PracticeTransition {
        guard case let .active(target) = snapshot.phase else { return nonActiveDisposition(for: stamp) }
        guard stamp == target.stamp else { return stampDisposition(for: stamp) }
        switch target.matching(resolution) {
        case .unrelated:
            return transition(.neutral)
        case .wrong:
            guard advanceClock(to: now) else { return transition(.accepted) }
            lastConsumedStamp = stamp
            guard let nextScore = snapshot.score.recording(.wrong) else { return interruptAfterOverflow() }
            snapshot = replacing(score: nextScore)
            requestRetry(for: target)
            return transition(.accepted)
        case .correct:
            guard advanceClock(to: now) else { return transition(.accepted) }
            lastConsumedStamp = stamp
            guard let nextScore = snapshot.score.recording(.correct) else { return interruptAfterOverflow() }
            snapshot = replacing(score: nextScore)
            return advanceAfterCorrect(target, now: now)
        }
    }

    public mutating func cancelAttempt(stamp: PracticeAttemptStamp, now: UInt64) -> PracticeTransition {
        guard case let .active(target) = snapshot.phase else { return nonActiveDisposition(for: stamp) }
        guard stamp == target.stamp else { return stampDisposition(for: stamp) }
        guard advanceClock(to: now) else { return transition(.accepted) }
        lastConsumedStamp = stamp
        requestRetry(for: target)
        return transition(.accepted)
    }

    public mutating func supplyTarget(_ target: PracticeTarget) -> PracticeTransition {
        guard case let .awaitingTarget(request) = snapshot.phase else { return transition(.neutral) }
        guard validSuppliedTarget(target, for: request) else {
            return transition(.neutral)
        }
        controlTarget = target
        pendingRequest = nil
        snapshot = replacing(phase: .active(target))
        return transition(.accepted)
    }

    public mutating func tick(stamp: PracticeAttemptStamp, now: UInt64) -> PracticeTransition {
        guard acceptsControl(stamp) else { return stampDisposition(for: stamp) }
        guard !lesson.isRecoveryLesson else { return transition(.neutral) }
        guard advanceClock(to: now) else { return transition(.accepted) }
        return transition(.accepted)
    }

    public mutating func pause(stamp: PracticeAttemptStamp, now: UInt64) -> PracticeTransition {
        switch snapshot.phase {
        case .paused:
            return transition(.neutral)
        case .terminal:
            return transition(.terminal)
        case .active, .awaitingTarget:
            break
        }
        guard acceptsControl(stamp) else { return stampDisposition(for: stamp) }
        guard !lesson.isRecoveryLesson else {
            snapshot = replacing(phase: .paused(
                target: controlTarget,
                pauseLessonCompletionPending: lesson.id == .pause))
            return transition(.accepted)
        }
        var clock = snapshot.clock
        guard clock.pause(at: now) else {
            terminalize(.interrupted)
            return transition(.accepted)
        }
        snapshot = replacing(
            phase: .paused(target: controlTarget, pauseLessonCompletionPending: false),
            clock: clock
        )
        return transition(.accepted)
    }

    public mutating func resume(
        pausedStamp: PracticeAttemptStamp,
        refreshedTarget: PracticeTarget,
        now: UInt64
    ) -> PracticeTransition {
        guard case let .paused(previous, pauseLessonCompletionPending) = snapshot.phase else {
            return nonActiveDisposition(for: pausedStamp)
        }
        guard pausedStamp == previous.stamp else { return stampDisposition(for: pausedStamp) }
        guard refreshedTarget.stamp.isFreshSuccessor(of: previous.stamp), validResumeTarget(refreshedTarget) else {
            return transition(.stale)
        }
        if lesson.isRecoveryLesson {
            pauseLessonReadyToConfirm = pauseLessonCompletionPending && lesson.id == .pause
            controlTarget = refreshedTarget
            pendingRequest = nil
            snapshot = replacing(phase: .active(refreshedTarget))
            return transition(.accepted)
        }
        var clock = snapshot.clock
        guard clock.resume(at: now) else {
            terminalize(.interrupted)
            return transition(.accepted)
        }
        controlTarget = refreshedTarget
        pendingRequest = nil
        snapshot = replacing(phase: .active(refreshedTarget), clock: clock)
        return transition(.accepted)
    }

    /// Called only after AppRuntime has confirmed the freshly activated,
    /// resumed Pause stage is visible. Resume alone never awards progress.
    public mutating func confirmVisiblePauseResume(
        stamp: PracticeAttemptStamp
    ) -> PracticeTransition {
        guard lesson.id == .pause,
              pauseLessonReadyToConfirm,
              case let .active(target) = snapshot.phase,
              stamp == target.stamp
        else { return transition(.neutral) }
        pauseLessonReadyToConfirm = false
        terminalize(.completed)
        return transition(.accepted)
    }

    /// Called only by AppRuntime when the app's actual Emergency Release &
    /// Pause command is observed against this exact, visibly acknowledged
    /// stage. Pause, resume, Escape and grid resolutions never reach this,
    /// and no resolution matches the Emergency target.
    public mutating func confirmEmergencyRelease(
        stamp: PracticeAttemptStamp
    ) -> PracticeTransition {
        guard lesson.id == .emergencyRelease,
              snapshot.mode == .guided,
              case let .active(target) = snapshot.phase,
              case .emergencyRelease = target.expectation,
              stamp == target.stamp
        else { return transition(.neutral) }
        lastConsumedStamp = stamp
        terminalize(.completed)
        return transition(.accepted)
    }

    public mutating func skip(stamp: PracticeAttemptStamp, now: UInt64) -> PracticeTransition {
        terminalControl(stamp: stamp, now: now, terminal: .skipped)
    }

    public mutating func abort(stamp: PracticeAttemptStamp, now: UInt64) -> PracticeTransition {
        terminalControl(stamp: stamp, now: now, terminal: .aborted)
    }

    public mutating func interrupt(stamp: PracticeAttemptStamp, now: UInt64) -> PracticeTransition {
        terminalControl(stamp: stamp, now: now, terminal: .interrupted)
    }

    private mutating func advanceAfterCorrect(_ target: PracticeTarget, now: UInt64) -> PracticeTransition {
        let targetCount = modeTargetCount
        if target.correctOrdinal + 1 < targetCount {
            let request = PracticeTargetRequest.next(correctOrdinal: target.correctOrdinal + 1)
            pendingRequest = request
            snapshot = replacing(phase: .awaitingTarget(request))
            return transition(.accepted)
        }
        if !lesson.isRecoveryLesson, !stopClock(at: now) {
            terminalize(.interrupted)
            return transition(.accepted)
        }
        terminalize(.completed)
        return transition(.accepted)
    }

    private var modeTargetCount: Int {
        switch snapshot.mode {
        case .guided: lesson.guidedTargetCount
        case .challenge: lesson.challengeTargetCount ?? 0
        }
    }

    private mutating func requestRetry(for target: PracticeTarget) {
        guard let reissued = target.reissued(with: successorStamp(from: target.stamp)) else {
            terminalize(.interrupted)
            return
        }
        controlTarget = reissued
        let request = PracticeTargetRequest.retry(reissued)
        pendingRequest = request
        snapshot = replacing(phase: .awaitingTarget(request))
    }

    private func valid(_ target: PracticeTarget, for request: PracticeTargetRequest) -> Bool {
        switch request {
        case let .retry(expected):
            return target == expected
        case let .next(correctOrdinal):
            return target == PracticeTargetGenerator.make(
                lessonID: lesson.id,
                correctOrdinal: correctOrdinal,
                seed: seed,
                layout: layout,
                stamp: target.stamp
            )
        }
    }

    private func validSuppliedTarget(_ target: PracticeTarget, for request: PracticeTargetRequest) -> Bool {
        switch request {
        case let .retry(expected):
            return expected.reissuedForReservedPresentation(with: target.stamp) == target
        case .next:
            return target.stamp.isFreshSuccessor(of: controlTarget.stamp) && valid(target, for: request)
        }
    }

    private func validResumeTarget(_ target: PracticeTarget) -> Bool {
        if let pendingRequest {
            switch pendingRequest {
            case let .retry(expected):
                return target == expected.reissued(with: target.stamp)
            case .next:
                return valid(target, for: pendingRequest)
            }
        }
        return target == controlTarget.reissued(with: target.stamp)
    }

    private func acceptsControl(_ stamp: PracticeAttemptStamp) -> Bool {
        switch snapshot.phase {
        case .active, .awaitingTarget, .paused:
            return stamp == controlTarget.stamp
        case .terminal:
            return false
        }
    }

    private mutating func terminalControl(stamp: PracticeAttemptStamp, now: UInt64, terminal: PracticeTerminal) -> PracticeTransition {
        guard !isTerminal else { return transition(.terminal) }
        guard acceptsControl(stamp) else { return stampDisposition(for: stamp) }
        if !lesson.isRecoveryLesson, !stopClock(at: now) { terminalize(.interrupted) }
        else { terminalize(terminal) }
        return transition(.accepted)
    }

    private mutating func terminalize(_ terminal: PracticeTerminal) {
        if terminal == .completed {
            switch snapshot.mode {
            case .guided:
                snapshot = replacing(progress: snapshot.progress.recordingGuidedOutcome(.completed, for: lesson.id))
            case .challenge:
                if let result = PracticeChallengeResult.completed(score: snapshot.score, elapsedNanoseconds: snapshot.clock.elapsedNanoseconds) {
                    snapshot = replacing(progress: snapshot.progress.recordingChallengeCompletion(.completed(result), for: lesson.id, scoringVersion: scoringVersion))
                }
            }
        }
        snapshot = replacing(phase: .terminal(terminal))
        pendingRequest = nil
    }

    private mutating func advanceClock(to now: UInt64) -> Bool {
        guard !lesson.isRecoveryLesson else { return true }
        var clock = snapshot.clock
        clock.advance(to: now)
        snapshot = replacing(clock: clock)
        guard clock.isValid else { terminalize(.interrupted); return false }
        return true
    }

    private mutating func stopClock(at now: UInt64) -> Bool {
        var clock = snapshot.clock
        guard clock.stop(at: now) else { return false }
        snapshot = replacing(clock: clock)
        return clock.isValid
    }

    private mutating func interruptAfterOverflow() -> PracticeTransition {
        terminalize(.interrupted)
        return transition(.accepted)
    }

    private var isTerminal: Bool {
        if case .terminal = snapshot.phase { return true }
        return false
    }

    private func stampDisposition(for stamp: PracticeAttemptStamp) -> PracticeTransition {
        guard !isTerminal else { return transition(.terminal) }
        return transition(lastConsumedStamp == stamp ? .duplicate : .stale)
    }

    private func nonActiveDisposition(for stamp: PracticeAttemptStamp) -> PracticeTransition {
        guard !isTerminal else { return transition(.terminal) }
        return stampDisposition(for: stamp)
    }

    private func transition(_ disposition: PracticeDisposition) -> PracticeTransition {
        PracticeTransition(snapshot: snapshot, disposition: disposition)
    }

    private func replacing(
        phase: PracticePhase? = nil,
        score: PracticeScoreSnapshot? = nil,
        clock: PracticeClock? = nil,
        progress: PracticeProgress? = nil
    ) -> PracticeSnapshot {
        PracticeSnapshot(
            lessonID: snapshot.lessonID,
            mode: snapshot.mode,
            phase: phase ?? snapshot.phase,
            score: score ?? snapshot.score,
            clock: clock ?? snapshot.clock,
            progress: progress ?? snapshot.progress
        )
    }

    private func successorStamp(from stamp: PracticeAttemptStamp) -> PracticeAttemptStamp {
        PracticeAttemptStamp(
            lessonGeneration: stamp.lessonGeneration,
            stageGeneration: stamp.stageGeneration,
            displayGeneration: stamp.displayGeneration,
            desktopContextGeneration: stamp.desktopContextGeneration,
            targetGeneration: stamp.targetGeneration &+ 1,
            presentationGeneration: stamp.presentationGeneration &+ 1
        )
    }
}
